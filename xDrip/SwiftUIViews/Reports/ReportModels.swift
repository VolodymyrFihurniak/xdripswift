//
//  ReportModels.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

enum GlucoseReportPeriod: Int, CaseIterable, Identifiable {
    case seven = 7
    case fourteen = 14
    case thirty = 30
    case sixty = 60
    case ninety = 90
    case oneEighty = 180
    case oneYear = 365

    var id: Int { rawValue }

    var title: String {
        return String(format: Texts_Common.statisticsShortDays, rawValue)
    }

    var clinicalTitle: String {
        return "\(rawValue)-day report"
    }

    var optionTitle: String {
        return "\(rawValue) \(Texts_Common.days)"
    }

    func clinicalTitle(language: GlucoseReportLanguage) -> String {
        language.text(.periodReportFormat, rawValue)
    }

    var fileTitle: String {
        return "\(rawValue) day CGM Report"
    }
}

/// The time a statistics request covers: a rolling period ending now, the running day, or whole
/// calendar days the person chose.
struct GlucoseReportWindow: Hashable {
    let start: Date
    let end: Date
    /// Midnight of the last calendar day in the window.
    let lastDay: Date
    /// Days the window covers. A rolling period keeps its nominal number of days.
    let dayCount: Int
    /// The running day alone: there is no full day to compare it with, and its time is counted so far.
    let isRunningDay: Bool

    static func rolling(days: Int, now: Date, calendar: Calendar = .current) -> GlucoseReportWindow {
        GlucoseReportWindow(start: now.addingTimeInterval(-Double(days) * 86_400), end: now,
                            lastDay: calendar.startOfDay(for: now), dayCount: days, isRunningDay: false)
    }

    /// Whole calendar days, both ends included and in either order, cut at `now`; a day after today
    /// counts as today.
    static func days(from first: Date, to last: Date, now: Date, calendar: Calendar = .current) -> GlucoseReportWindow {
        let today = calendar.startOfDay(for: now)
        let one = min(calendar.startOfDay(for: first), today)
        let other = min(calendar.startOfDay(for: last), today)
        let firstDay = min(one, other)
        let lastDay = max(one, other)
        let following = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay.addingTimeInterval(86_400)
        let count = (calendar.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0) + 1
        return GlucoseReportWindow(start: firstDay, end: min(now, following), lastDay: lastDay,
                                   dayCount: count, isRunningDay: count == 1 && lastDay == today)
    }

    /// The `count` whole days before today: what the PDF report covers, so that no day is cut in two.
    static func completeDays(_ count: Int, now: Date, calendar: Calendar = .current) -> GlucoseReportWindow {
        let today = calendar.startOfDay(for: now)
        let days = max(1, count)
        let first = calendar.date(byAdding: .day, value: -days, to: today) ?? today.addingTimeInterval(-Double(days) * 86_400)
        let last = calendar.date(byAdding: .day, value: -1, to: today) ?? first
        return GlucoseReportWindow(start: first, end: today, lastDay: last, dayCount: days, isRunningDay: false)
    }

    /// Readings a five-minute sensor would give in the window.
    var expectedReadings: Int {
        max(1, Int((end.timeIntervalSince(start) / 86_400 * Double(GlucoseReportClinicalConstants.expectedReadingsPerDay)).rounded()))
    }

    /// Days to divide by for a per-day average; a window shorter than a day counts as one.
    var averagingDays: Double {
        max(1, end.timeIntervalSince(start) / 86_400)
    }

    /// Daily trend points up to two weeks, three-day points up to 45 days, weekly ones beyond.
    var trendBucket: (duration: TimeInterval, interval: GlucoseReportTrendInterval) {
        if dayCount <= 14 { return (24 * 60 * 60, .daily) }
        if dayCount <= 45 { return (3 * 24 * 60 * 60, .threeDay) }
        return (7 * 24 * 60 * 60, .weekly)
    }
}

enum GlucoseReportAIDPeriod: Int, CaseIterable, Identifiable {
    case notIncluded = 0
    case three = 3

    var id: Int { rawValue }
}

enum GlucoseReportLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case dutch = "nl"
    case german = "de"
    case italian = "it"
    case portuguese = "pt"
    case ukrainian = "uk"

    var id: String { rawValue }

    /// The report language when none was chosen: Ukrainian on a Ukrainian device, else English.
    static var defaultLanguage: GlucoseReportLanguage {
        Locale.preferredLanguages.first?.hasPrefix("uk") == true ? .ukrainian : .english
    }

    var title: String {
        switch self {
        case .english:
            return "English"
        case .spanish:
            return "Español"
        case .french:
            return "Français"
        case .dutch:
            return "Nederlands"
        case .german:
            return "Deutsch"
        case .italian:
            return "Italiano"
        case .portuguese:
            return "Português"
        case .ukrainian:
            return "Українська"
        }
    }

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    func text(_ key: GlucoseReportText) -> String {
        switch self {
        case .english:
            return key.english
        case .spanish:
            return key.spanish
        case .french:
            return key.french
        case .dutch:
            return key.dutch
        case .german:
            return key.german
        case .italian:
            return key.italian
        case .portuguese:
            return key.portuguese
        case .ukrainian:
            return key.ukrainian
        }
    }

    func text(_ key: GlucoseReportText, _ arguments: CVarArg...) -> String {
        text(key, arguments: arguments)
    }

    func text(_ key: GlucoseReportText, arguments: [CVarArg]) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }
}

enum GlucoseReportPaperSize: String, CaseIterable, Identifiable {
    case a4
    case usLetter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4:
            return "A4"
        case .usLetter:
            return "US Letter"
        }
    }

    var pageSize: CGSize {
        switch self {
        case .a4:
            return CGSize(width: 595.2, height: 841.8)
        case .usLetter:
            return CGSize(width: 612, height: 792)
        }
    }

    static var localeDefault: GlucoseReportPaperSize {
        Locale.current.region?.identifier == "US" ? .usLetter : .a4
    }
}

/// Who the PDF report is for (fork extension).
enum GlucoseReportKind: String, CaseIterable, Identifiable {
    /// The report with the chosen sections.
    case doctor
    /// One page for the person: time in range, what repeats, and a day-by-hour grid. Sections do not apply.
    case personal

    var id: String { rawValue }
}

struct GlucoseReportConfiguration {
    var patientName: String
    var patientID: String
    var period: GlucoseReportPeriod
    var aidPeriod: GlucoseReportAIDPeriod
    var paperSize: GlucoseReportPaperSize
    var language: GlucoseReportLanguage
    // Keep every report page in the units selected when generation started.
    var usesIFCC: Bool = false
    /// Set for today and for chosen dates (Statistics screen); nil means the `period` days that end
    /// now. `period` is ignored when it is set.
    var window: GlucoseReportWindow? = nil
    /// The optional pages of the PDF report.
    var sections: GlucoseReportSections = .standard
    var kind: GlucoseReportKind = .doctor

    func text(_ key: GlucoseReportText) -> String {
        language.text(key)
    }

    func text(_ key: GlucoseReportText, _ arguments: CVarArg...) -> String {
        language.text(key, arguments: arguments)
    }
}

struct GlucoseReport: Identifiable, Hashable {
    let id = UUID()
    let configuration: GlucoseReportConfiguration
    let generatedAt: Date
    let analytics: GlucoseReportAnalytics
    let pdfURL: URL
    let passwordToOpen: String?

    static func == (lhs: GlucoseReport, rhs: GlucoseReport) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct GlucoseReportAnalytics {
    let periodStart: Date
    let periodEnd: Date
    let firstReading: Date?
    let lastReading: Date?
    let sampleCount: Int
    let dataCapturePercentage: Double
    let readingsPerDay: Double
    let usesMgDl: Bool
    let averageMgDl: Double
    let standardDeviationMgDl: Double
    let coefficientOfVariation: Double
    let gmiPercentage: Double
    let rangeDistribution: GlucoseReportRangeDistribution
    let tightRangeDistribution: GlucoseReportRangeDistribution
    let agpPoints: [GlucoseReportAGPPoint]
    let dailyGlucoseProfiles: [GlucoseReportDailyGlucoseProfile]
    let dailySummaries: [GlucoseReportDailySummary]
    let trendPoints: [GlucoseReportTrendPoint]
    let sensorCount: Int
    let averageSensorDuration: TimeInterval?
    let calibrationCount: Int
    let aidAnalytics: GlucoseReportAIDAnalytics?
    let lowEventCount: Int
    let veryLowEventCount: Int
    let highEventCount: Int
    let veryHighEventCount: Int
    /// Readings of each hour of the day (local time) in the five bands; 24 entries, or none.
    var hourlyRanges: [GlucoseReportHourRanges] = []
    /// Recurring lows and very highs by time of day and the rise after meals.
    var insights = GlucoseReportInsights()
    /// The readings against the fingersticks of the period (xDrip+ accuracy evaluation).
    var sensorAccuracy = SensorAccuracyReport()
    /// Glycemia Risk Index, LBGI/HBGI, MAGE, MODD, GVI and the comparison with the period before (JugglucoNG statistics).
    var advancedMetrics: GlucoseAdvancedMetrics?
    /// The window is the running day alone (`GlucoseReportWindow.isRunningDay`).
    var isRunningDay = false
    /// Lows and highs as events, oldest first, and their figures.
    var episodes: [GlucoseReportEpisode] = []
    var lowEpisodes = GlucoseReportEpisodeSummary()
    var highEpisodes = GlucoseReportEpisodeSummary()
    /// Seven entries from the calendar's first weekday, or none.
    var weekdays: [GlucoseReportWeekday] = []
    /// The insulin of `trendPoints` holds automatic basal too (CareLink); from Nightscout it is boluses alone.
    var trendInsulinIncludesBasal = false
    /// Textual conclusions of the period, at most `GlucoseReportFinding.maximum`.
    var findings: [GlucoseReportFinding] = []

    var hasData: Bool {
        sampleCount > 0
    }

    /// The days of the report that have readings, oldest first (the daily log of the report).
    var daysWithReadings: [GlucoseReportDailySummary] {
        dailySummaries.filter { $0.sampleCount > 0 }
    }

    /// Minutes with readings so far today, when the window is the running day alone; else nil.
    var measuredMinutesSoFar: Int? {
        isRunningDay ? dailySummaries.last?.measuredMinutes ?? 0 : nil
    }
}

/// JugglucoNG's range flow by hour (`hourlyStats`): readings of one hour of the day in the five
/// consensus bands, with the same limits as `rangeDistribution`.
struct GlucoseReportHourRanges: Equatable {
    var veryLow = 0
    var low = 0
    var target = 0
    var high = 0
    var veryHigh = 0

    var total: Int { veryLow + low + target + high + veryHigh }

    static let allHours = (1 << 24) - 1

    /// Minutes the chosen hours stand for: their length in a day for whole periods, or, while the
    /// only day is still running, their share (by readings) of the `measuredMinutes` so far.
    static func minutes(_ hours: [GlucoseReportHourRanges], mask: Int, measuredMinutes: Int?) -> Int {
        let effective = mask == 0 ? allHours : mask
        guard let measuredMinutes else {
            return (0..<24).filter { effective & (1 << $0) != 0 }.count * 60
        }
        let all = combined(hours, mask: 0).total
        guard all > 0 else { return 0 }
        return Int((Double(measuredMinutes) * Double(combined(hours, mask: mask).total) / Double(all)).rounded())
    }

    mutating func add(mgDl: Double) {
        if mgDl < GlucoseReportClinicalConstants.veryLowMgDl {
            veryLow += 1
        } else if mgDl < GlucoseReportClinicalConstants.timeInRangeLowMgDl {
            low += 1
        } else if mgDl <= GlucoseReportClinicalConstants.timeInRangeHighMgDl {
            target += 1
        } else if mgDl <= GlucoseReportClinicalConstants.veryHighMgDl {
            high += 1
        } else {
            veryHigh += 1
        }
    }

    static func + (lhs: GlucoseReportHourRanges, rhs: GlucoseReportHourRanges) -> GlucoseReportHourRanges {
        GlucoseReportHourRanges(veryLow: lhs.veryLow + rhs.veryLow, low: lhs.low + rhs.low, target: lhs.target + rhs.target,
                                high: lhs.high + rhs.high, veryHigh: lhs.veryHigh + rhs.veryHigh)
    }

    /// 24 entries, hour 0 first.
    static func make(samples: [(date: Date, mgDl: Double)], calendar: Calendar = .current) -> [GlucoseReportHourRanges] {
        var hours = Array(repeating: GlucoseReportHourRanges(), count: 24)
        for sample in samples {
            let hour = calendar.component(.hour, from: sample.date)
            guard hours.indices.contains(hour) else { continue }
            hours[hour].add(mgDl: sample.mgDl)
        }
        return hours
    }

    /// The hours in `mask` (bit 0 = 00:00–01:00) together; 0 or all bits = the whole day.
    static func combined(_ hours: [GlucoseReportHourRanges], mask: Int) -> GlucoseReportHourRanges {
        let effective = mask == 0 ? allHours : mask
        return hours.enumerated().reduce(GlucoseReportHourRanges()) { sum, entry in
            effective & (1 << entry.offset) != 0 ? sum + entry.element : sum
        }
    }

    /// Percentages of the five bands; nil without readings.
    var distribution: GlucoseReportRangeDistribution? {
        guard total > 0 else { return nil }
        let count = Double(total)
        return GlucoseReportRangeDistribution(veryLow: Double(veryLow) / count * 100, low: Double(low) / count * 100,
                                              target: Double(target) / count * 100, high: Double(high) / count * 100,
                                              veryHigh: Double(veryHigh) / count * 100)
    }
}

/// Patterns in the period (fork extension): lows and very highs that keep starting in the same
/// two hours of the day on different days, and how far glucose rises after meals by meal time.
/// Plain counts and averages of the readings and logged carbs, not a diagnosis.
struct GlucoseReportInsights: Equatable {
    struct RecurringEpisodes: Equatable {
        /// First hour of the two-hour block, local time.
        let startHour: Int
        /// Different days with an episode starting in the block.
        let days: Int
    }

    enum Meal: Int, CaseIterable {
        case breakfast, lunch, dinner

        /// Breakfast 05:00–11:00, lunch 11:00–16:00, dinner 16:00–22:00; other hours are no meal time.
        static func at(hour: Int) -> Meal? {
            switch hour {
            case 5..<11: return .breakfast
            case 11..<16: return .lunch
            case 16..<22: return .dinner
            default: return nil
            }
        }
    }

    struct MealRise: Equatable {
        let meal: Meal
        /// Mean of highest reading within three hours − reading at the meal, mg/dL.
        let averageRiseMgDl: Double
        let meals: Int
    }

    static let blockHours = 2
    static let minimumDays = 3
    static let minimumMeals = 3
    static let maximumBlocks = 3
    static let minimumMealGrams = 10.0
    static let mealCluster: TimeInterval = 30 * 60
    static let riseWindow: TimeInterval = 3 * 60 * 60
    static let baselineTolerance: TimeInterval = 10 * 60
    /// An episode continues across readings at most this far apart, as the report's event counts.
    static let episodeGap: TimeInterval = 15 * 60

    var recurringLows: [RecurringEpisodes] = []
    var recurringHighs: [RecurringEpisodes] = []
    var mealRises: [MealRise] = []

    var isEmpty: Bool { recurringLows.isEmpty && recurringHighs.isEmpty && mealRises.isEmpty }

    /// - Parameters:
    ///   - samples: readings, ascending.
    ///   - carbs: carb entries (date, grams), any order.
    static func make(samples: [(date: Date, mgDl: Double)], carbs: [(date: Date, grams: Double)],
                     calendar: Calendar = .current) -> GlucoseReportInsights {
        GlucoseReportInsights(
            recurringLows: recurring(episodeStarts(samples, threshold: GlucoseReportClinicalConstants.timeInRangeLowMgDl, isBelow: true),
                                     calendar: calendar),
            recurringHighs: recurring(episodeStarts(samples, threshold: GlucoseReportClinicalConstants.veryHighMgDl, isBelow: false),
                                      calendar: calendar),
            mealRises: mealRises(samples: samples, carbs: carbs, calendar: calendar))
    }

    /// Start of every episode below (or above) `threshold`; an episode continues while the
    /// readings that meet the condition are at most `episodeGap` apart.
    static func episodeStarts(_ samples: [(date: Date, mgDl: Double)], threshold: Double, isBelow: Bool) -> [Date] {
        var starts: [Date] = []
        var lastMatch: Date?
        for sample in samples {
            guard isBelow ? sample.mgDl < threshold : sample.mgDl > threshold else { continue }
            if lastMatch.map({ sample.date.timeIntervalSince($0) > episodeGap }) ?? true { starts.append(sample.date) }
            lastMatch = sample.date
        }
        return starts
    }

    /// Two-hour blocks with episodes starting on at least `minimumDays` different days, most days first.
    static func recurring(_ starts: [Date], calendar: Calendar) -> [RecurringEpisodes] {
        var daysByBlock: [Int: Set<Date>] = [:]
        for start in starts {
            let block = calendar.component(.hour, from: start) / blockHours * blockHours
            daysByBlock[block, default: []].insert(calendar.startOfDay(for: start))
        }
        return daysByBlock.filter { $0.value.count >= minimumDays }
            .map { RecurringEpisodes(startHour: $0.key, days: $0.value.count) }
            .sorted { $0.days != $1.days ? $0.days > $1.days : $0.startHour < $1.startHour }
            .prefix(maximumBlocks).map { $0 }
    }

    /// Mean rise after meals by meal time, with at least `minimumMeals` measured meals. Carbs
    /// within 30 minutes of a meal's first entry belong to it; a meal needs 10 g, a reading within
    /// 10 minutes of it and readings at least two hours on.
    static func mealRises(samples: [(date: Date, mgDl: Double)], carbs: [(date: Date, grams: Double)],
                          calendar: Calendar) -> [MealRise] {
        var rises: [Meal: [Double]] = [:]
        let sortedCarbs = carbs.filter { $0.grams.isFinite && $0.grams > 0 }.sorted { $0.date < $1.date }
        var index = 0
        while index < sortedCarbs.count {
            let start = sortedCarbs[index].date
            var grams = 0.0
            while index < sortedCarbs.count, sortedCarbs[index].date.timeIntervalSince(start) <= mealCluster {
                grams += sortedCarbs[index].grams
                index += 1
            }
            guard grams >= minimumMealGrams, let meal = Meal.at(hour: calendar.component(.hour, from: start)),
                  let baseline = samples.min(by: { abs($0.date.timeIntervalSince(start)) < abs($1.date.timeIntervalSince(start)) }),
                  abs(baseline.date.timeIntervalSince(start)) <= baselineTolerance else { continue }
            let after = samples.filter { $0.date > start && $0.date <= start.addingTimeInterval(riseWindow) }
            guard let last = after.last, last.date.timeIntervalSince(start) >= 2 * 60 * 60,
                  let peak = after.map(\.mgDl).max() else { continue }
            rises[meal, default: []].append(max(peak - baseline.mgDl, 0))
        }
        return Meal.allCases.compactMap { meal in
            guard let values = rises[meal], values.count >= minimumMeals else { return nil }
            return MealRise(meal: meal, averageRiseMgDl: values.reduce(0, +) / Double(values.count), meals: values.count)
        }
    }
}

/// A low or high excursion as one event (Glucy `StatsAnalytics.detectEpisodes`): readings past the consensus limit form a
/// run, runs at most 15 minutes apart are one, more than 30 minutes without readings ends one, and a run shorter than
/// 15 minutes is noise. Four percent below range is a different problem as one long night than as a dozen short dips.
struct GlucoseReportEpisode: Equatable, Identifiable {
    enum Kind: Equatable {
        case low, high
    }

    let kind: Kind
    /// First reading past the limit.
    let start: Date
    /// One reading interval after the last reading past the limit.
    let end: Date
    /// Lowest reading of a low, highest of a high, mg/dL.
    let extremeMgDl: Double
    /// Past the very low (54) or very high (250) limit.
    let isSevere: Bool

    var id: String { "\(kind)\(start.timeIntervalSince1970)" }

    var durationMinutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

/// The episodes of one kind in numbers (Glucy `summarizeEpisodes`).
struct GlucoseReportEpisodeSummary: Equatable {
    var count = 0
    var severeCount = 0
    var medianDurationMinutes = 0
    var longestDurationMinutes = 0
    var totalMinutes = 0
    var perDay = 0.0
    /// First hour of the four-hour block in which most of them start.
    var busiestBlockStartHour = 0
    var busiestBlockCount = 0
}

enum GlucoseReportEpisodes {
    static let minimumDuration: TimeInterval = 15 * 60
    static let mergeWindow: TimeInterval = 15 * 60
    static let maximumGap: TimeInterval = 30 * 60
    static let defaultCadence: TimeInterval = 5 * 60
    static let blockHours = 4

    /// Median interval between readings (ascending), of those from 1 to 15 minutes apart, so a one-minute
    /// sensor is not counted as five times a five-minute one; 5 minutes when there are too few.
    static func cadence(_ dates: [Date]) -> TimeInterval {
        guard dates.count >= 3 else { return defaultCadence }
        var intervals: [TimeInterval] = []
        for index in 1..<dates.count {
            let interval = dates[index].timeIntervalSince(dates[index - 1])
            if interval >= 60, interval <= 15 * 60 { intervals.append(interval) }
        }
        guard !intervals.isEmpty else { return defaultCadence }
        intervals.sort()
        return intervals[intervals.count / 2]
    }

    /// Lows and highs of the readings (ascending), oldest first.
    static func detect(samples: [(date: Date, mgDl: Double)]) -> [GlucoseReportEpisode] {
        guard samples.count >= 2 else { return [] }
        let interval = cadence(samples.map(\.date))
        return (scan(samples, kind: .low, cadence: interval) + scan(samples, kind: .high, cadence: interval))
            .sorted { $0.start < $1.start }
    }

    private static func scan(_ samples: [(date: Date, mgDl: Double)], kind: GlucoseReportEpisode.Kind,
                             cadence: TimeInterval) -> [GlucoseReportEpisode] {
        let isLow = kind == .low
        let limit = isLow ? GlucoseReportClinicalConstants.timeInRangeLowMgDl : GlucoseReportClinicalConstants.timeInRangeHighMgDl
        let severeLimit = isLow ? GlucoseReportClinicalConstants.veryLowMgDl : GlucoseReportClinicalConstants.veryHighMgDl

        return excursions(samples, isLow: isLow, limit: limit, cadence: cadence).map { run in
            GlucoseReportEpisode(kind: kind, start: run.start, end: run.end, extremeMgDl: run.extreme,
                                 isSevere: isLow ? run.extreme < severeLimit : run.extreme > severeLimit)
        }
    }

    /// Runs past `limit` (under it for a low), oldest first: merged over short returns, ended by a gap in
    /// the readings and kept from `minimumDuration` on. `end` is one reading interval after the last reading.
    static func excursions(_ samples: [(date: Date, mgDl: Double)], isLow: Bool, limit: Double,
                           cadence: TimeInterval) -> [(start: Date, end: Date, extreme: Double)] {
        func isPast(_ value: Double) -> Bool { isLow ? value < limit : value > limit }
        func worse(_ a: Double, _ b: Double) -> Double { isLow ? min(a, b) : max(a, b) }

        struct Run {
            let start: Date
            var end: Date
            var extreme: Double
        }

        var runs: [Run] = []
        var isOpen = false
        var previous: Date?
        for sample in samples {
            if let previous, sample.date.timeIntervalSince(previous) > maximumGap { isOpen = false }
            previous = sample.date
            guard isPast(sample.mgDl) else {
                isOpen = false
                continue
            }
            if isOpen {
                runs[runs.count - 1].end = sample.date
                runs[runs.count - 1].extreme = worse(runs[runs.count - 1].extreme, sample.mgDl)
            } else {
                runs.append(Run(start: sample.date, end: sample.date, extreme: sample.mgDl))
                isOpen = true
            }
        }

        // A brief return inside the limits does not end an excursion.
        var merged: [Run] = []
        for run in runs {
            if let last = merged.last, run.start.timeIntervalSince(last.end) <= mergeWindow {
                merged[merged.count - 1].end = run.end
                merged[merged.count - 1].extreme = worse(last.extreme, run.extreme)
            } else {
                merged.append(run)
            }
        }

        return merged.compactMap { run in
            // The last reading still stands for one interval.
            let end = run.end.addingTimeInterval(cadence)
            guard end.timeIntervalSince(run.start) >= minimumDuration else { return nil }
            return (start: run.start, end: end, extreme: run.extreme)
        }
    }

    static func summary(_ episodes: [GlucoseReportEpisode], kind: GlucoseReportEpisode.Kind, days: Double,
                        calendar: Calendar = .current) -> GlucoseReportEpisodeSummary {
        let matching = episodes.filter { $0.kind == kind }
        guard !matching.isEmpty else { return GlucoseReportEpisodeSummary() }
        let durations = matching.map(\.durationMinutes).sorted()
        var blocks = [Int](repeating: 0, count: 24 / blockHours)
        for episode in matching {
            blocks[calendar.component(.hour, from: episode.start) / blockHours] += 1
        }
        let busiest = blocks.indices.max { blocks[$0] < blocks[$1] } ?? 0
        return GlucoseReportEpisodeSummary(
            count: matching.count,
            severeCount: matching.filter(\.isSevere).count,
            medianDurationMinutes: durations[durations.count / 2],
            longestDurationMinutes: durations[durations.count - 1],
            totalMinutes: durations.reduce(0, +),
            perDay: days > 0 ? Double(matching.count) / days : 0,
            busiestBlockStartHour: busiest * blockHours,
            busiestBlockCount: blocks[busiest])
    }
}

/// One day of the week over the period (Glucy `weekdayStats`): Mondays against Mondays.
struct GlucoseReportWeekday: Equatable, Identifiable {
    /// `Calendar` weekday, 1 = Sunday.
    let weekday: Int
    /// Its readings in the five bands.
    var ranges = GlucoseReportHourRanges()
    var averageMgDl = 0.0
    var dayCount = 0

    var id: Int { weekday }
    var readingCount: Int { ranges.total }

    /// Seven entries from the calendar's first weekday, with or without readings.
    static func make(samples: [(date: Date, mgDl: Double)], calendar: Calendar = .current) -> [GlucoseReportWeekday] {
        var sums: [Int: Double] = [:]
        var ranges: [Int: GlucoseReportHourRanges] = [:]
        var days: [Int: Set<Date>] = [:]
        for sample in samples {
            let weekday = calendar.component(.weekday, from: sample.date)
            sums[weekday, default: 0] += sample.mgDl
            ranges[weekday, default: GlucoseReportHourRanges()].add(mgDl: sample.mgDl)
            days[weekday, default: []].insert(calendar.startOfDay(for: sample.date))
        }
        return (0..<7).map { offset in
            let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
            let bands = ranges[weekday] ?? GlucoseReportHourRanges()
            return GlucoseReportWeekday(weekday: weekday, ranges: bands,
                                        averageMgDl: bands.total > 0 ? (sums[weekday] ?? 0) / Double(bands.total) : 0,
                                        dayCount: days[weekday]?.count ?? 0)
        }
    }
}

/// Textual conclusions of the period (Glucy `StatsAnalytics.findings`, plus the night drift of its earlier screen),
/// most actionable first. Lows that cluster at one time of day are left to the recurring lows of `GlucoseReportInsights`.
enum GlucoseReportFinding: Equatable {
    case sensorGaps(coveragePercent: Int)
    case severeLows(count: Int, lowMinutes: Int)
    case longHighs(longestMinutes: Int, count: Int)
    case dayPartHigh(part: GlucoseReportDayPart, averageMgDl: Double, differenceMgDl: Double)
    case dayPartLow(part: GlucoseReportDayPart, averageMgDl: Double, differenceMgDl: Double)
    case nightDrift(nightMgDl: Double, dayMgDl: Double)
    case trendUp(points: Int, previousPercent: Int)
    case trendDown(points: Int, previousPercent: Int)
    case steadyDays(days: Int)
    case unevenDays(count: Int, days: Int)
    case variability(cvPercent: Int)
    case onTarget(inRangePercent: Int, cvPercent: Int)

    static let maximum = 5
    static let minimumCoveragePercent = 70.0
    static let longHighMinutes = 180
    static let dayPartDifferenceMgDl = 15.0
    static let nightDriftMgDl = 20.0
    static let trendPoints = 3.0
    static let variabilityCVPercent = 36.0
    static let goodDayPercent = 70.0
    static let roughDayPercent = 50.0

    /// - Parameters:
    ///   - samples: readings of the window, ascending.
    ///   - inRangePercent: share of them from 70 to 180 mg/dL.
    ///   - dayInRangePercents: that share for every day with readings.
    ///   - hasPatterns: recurring lows or highs or meal rises are shown, so "on target" would be wrong.
    ///   - coveragePercent: the period's data capture; nil counts the readings against the sensor's interval.
    static func make(samples: [(date: Date, mgDl: Double)], start: Date, end: Date,
                     averageMgDl: Double, cvPercent: Double, inRangePercent: Double,
                     lows: GlucoseReportEpisodeSummary, highs: GlucoseReportEpisodeSummary,
                     dayInRangePercents: [Double], comparison: GlucosePeriodComparison?,
                     hasPatterns: Bool, coveragePercent: Double? = nil, calendar: Calendar = .current) -> [GlucoseReportFinding] {
        guard !samples.isEmpty else { return [] }
        var findings: [GlucoseReportFinding] = []

        // Coverage against the sensor's own reading interval.
        let interval = GlucoseReportEpisodes.cadence(samples.map(\.date))
        let expected = max(1, max(end.timeIntervalSince(start), interval) / interval)
        let coverage = coveragePercent ?? min(100, Double(samples.count) / expected * 100)
        if coverage < minimumCoveragePercent {
            findings.append(.sensorGaps(coveragePercent: Int(coverage.rounded())))
        }
        if lows.severeCount > 0 {
            findings.append(.severeLows(count: lows.severeCount, lowMinutes: lows.totalMinutes))
        }
        if highs.longestDurationMinutes >= longHighMinutes {
            findings.append(.longHighs(longestMinutes: highs.longestDurationMinutes, count: highs.count))
        }

        var hourly = [[Double]](repeating: [], count: 24)
        for sample in samples {
            let hour = calendar.component(.hour, from: sample.date)
            if hourly.indices.contains(hour) { hourly[hour].append(sample.mgDl) }
        }
        let night = averageOfMedians(hourly[0...5])
        let day = averageOfMedians(hourly[10...18])
        var drift: GlucoseReportFinding?
        if let night, let day, night - day > nightDriftMgDl {
            drift = .nightDrift(nightMgDl: night, dayMgDl: day)
        }

        // The day part furthest from the whole period's average, either way.
        let parts: [(part: GlucoseReportDayPart, average: Double)] = GlucoseReportDayPart.allCases.compactMap { part in
            let values = hourly[part.rawValue..<(part.rawValue + 6)].flatMap { $0 }
            return values.isEmpty ? nil : (part, values.reduce(0, +) / Double(values.count))
        }
        if parts.count >= 3,
           let outlier = parts.max(by: { abs($0.average - averageMgDl) < abs($1.average - averageMgDl) }),
           abs(outlier.average - averageMgDl) >= dayPartDifferenceMgDl {
            if outlier.average > averageMgDl {
                // A high night is told by the drift when that shows.
                if !(outlier.part == .night && drift != nil) {
                    findings.append(.dayPartHigh(part: outlier.part, averageMgDl: outlier.average, differenceMgDl: outlier.average - averageMgDl))
                }
            } else {
                findings.append(.dayPartLow(part: outlier.part, averageMgDl: outlier.average, differenceMgDl: averageMgDl - outlier.average))
            }
        }
        if let drift {
            findings.append(drift)
        }

        if let comparison, abs(comparison.inRangeDelta) >= trendPoints {
            let points = Int(abs(comparison.inRangeDelta).rounded())
            let previous = Int(comparison.previous.inRangePercent.rounded())
            findings.append(comparison.inRangeDelta > 0 ? .trendUp(points: points, previousPercent: previous)
                                                        : .trendDown(points: points, previousPercent: previous))
        }

        if dayInRangePercents.count >= 5, dayInRangePercents.allSatisfy({ $0 >= goodDayPercent }) {
            findings.append(.steadyDays(days: dayInRangePercents.count))
        } else if dayInRangePercents.count >= 7 {
            let rough = dayInRangePercents.filter { $0 < roughDayPercent }.count
            if rough >= 2 {
                findings.append(.unevenDays(count: rough, days: dayInRangePercents.count))
            }
        }

        if cvPercent > variabilityCVPercent {
            findings.append(.variability(cvPercent: Int(cvPercent.rounded())))
        }

        if findings.isEmpty, !hasPatterns, inRangePercent >= goodDayPercent, cvPercent <= variabilityCVPercent {
            findings.append(.onTarget(inRangePercent: Int(inRangePercent.rounded()), cvPercent: Int(cvPercent.rounded())))
        }
        return Array(findings.prefix(maximum))
    }

    /// The mean of the hourly medians of the hours with readings, as the AGP's median line.
    private static func averageOfMedians(_ hours: ArraySlice<[Double]>) -> Double? {
        let medians: [Double] = hours.compactMap { values in
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            let middle = sorted.count / 2
            return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        }
        return medians.isEmpty ? nil : medians.reduce(0, +) / Double(medians.count)
    }
}

/// JugglucoNG's four six-hour blocks of the day.
enum GlucoseReportDayPart: Int, CaseIterable, Identifiable {
    case night = 0, morning = 6, afternoon = 12, evening = 18

    var id: Int { rawValue }
    var hourMask: Int { ((1 << 6) - 1) << rawValue }

    /// Adds the block to `mask`, or takes it away when all its hours are already chosen; choosing
    /// every hour goes back to the whole day (0).
    static func toggled(_ part: GlucoseReportDayPart, in mask: Int) -> Int {
        let next = mask & part.hourMask == part.hourMask ? mask & ~part.hourMask : mask | part.hourMask
        return next == GlucoseReportHourRanges.allHours ? 0 : next
    }
}

struct GlucoseReportAIDAnalytics {
    let systemName: String?
    let systemVersion: String?
    let pumpManufacturer: String?
    let pumpModel: String?
    let calculationDays: Int
    let periodDays: Int
    let loopalyzerStartDate: Date
    let loopalyzerEndDate: Date
    let loopingTimePercentage: Double
    let averageTDD: Double?
    let averageCarbsPerDay: Double?
    let pumpSuspensionTime: TimeInterval?
    let latestReservoir: Double?
    let latestPumpBatteryPercentage: Int?
    /// True only when the provider publishes an algorithm-calculated, time-varying COB value.
    /// CareLink meal entries remain available as chart markers even though this is false.
    let supportsCOB: Bool
    /// True only when an imported scheduled basal profile supports both scheduled and delta charts.
    let supportsScheduledBasalAnalytics: Bool
    let loopalyzerPoints: [GlucoseReportLoopalyzerPoint]
    let insulinTreatmentMarkers: [GlucoseReportLoopalyzerTreatmentMarker]
    let carbTreatmentMarkers: [GlucoseReportLoopalyzerTreatmentMarker]
    let profileSchedules: [GlucoseReportAIDProfileSchedule]

    var systemDescription: String {
        let name = systemName ?? "AID"
        guard let systemVersion, !systemVersion.isEmpty else { return name }
        return "\(name) (\(systemVersion))"
    }

    var pumpDescription: String? {
        let description = [pumpManufacturer, pumpModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return description.isEmpty ? nil : description
    }
}

struct GlucoseReportLoopalyzerPoint: Identifiable {
    /// Looping analytics are calculated in quarter-hour buckets. `minuteOfDay` is the
    /// inclusive start of that bucket, not the timestamp of a point sample.
    static let bucketDurationMinutes = 15

    let id = UUID()
    let minuteOfDay: Int
    let glucoseMgDl: Double?
    let scheduledBasalRate: Double?
    let basalDeltaRate: Double?
    let iob: Double?
    let cob: Double?

    var bucketStartMinute: Double {
        Double(minuteOfDay)
    }

    var bucketMidpointMinute: Double {
        min(bucketStartMinute + Double(Self.bucketDurationMinutes) / 2, 1440)
    }

    var bucketEndMinute: Double {
        min(bucketStartMinute + Double(Self.bucketDurationMinutes), 1440)
    }

    var bucketBarStartMinute: Double {
        min(bucketStartMinute + 1.5, 1440)
    }

    var bucketBarEndMinute: Double {
        max(bucketEndMinute - 1.5, bucketBarStartMinute)
    }
}

struct GlucoseReportLoopalyzerTreatmentMarker: Identifiable {
    let id = UUID()
    let minuteOfDay: Int
    let amount: Double
}

struct GlucoseReportAIDProfileSchedule: Identifiable {
    struct ScheduleValue: Identifiable {
        let id = UUID()
        let secondsFromMidnight: Int
        let value: Double
    }

    let id = UUID()
    let name: String
    let startDate: Date
    let basal: [ScheduleValue]
    let carbRatio: [ScheduleValue]
    let sensitivity: [ScheduleValue]
}

struct GlucoseReportRangeDistribution {
    let veryLow: Double
    let low: Double
    let target: Double
    let high: Double
    let veryHigh: Double

    func timeInRangeBuckets(usesMgDl: Bool, totalMinutes: Int = 24 * 60) -> [GlucoseReportRangeBucket] {
        makeBuckets(
            distribution: GlucoseRangeDistribution(below: veryLow + low, inRange: target, above: high + veryHigh),
            totalMinutes: totalMinutes,
            keys: [.low, .inRange, .high],
            details: [
                rangeLabel(upperMgDl: GlucoseReportClinicalConstants.timeInRangeLowMgDl, usesMgDl: usesMgDl),
                rangeLabel(lowerMgDl: GlucoseReportClinicalConstants.timeInRangeLowMgDl, upperMgDl: GlucoseReportClinicalConstants.timeInRangeHighMgDl, usesMgDl: usesMgDl),
                rangeLabel(lowerMgDl: GlucoseReportClinicalConstants.timeInRangeHighMgDl, usesMgDl: usesMgDl)
            ]
        )
    }

    static let timeInRangeSourceURL = "https://doi.org/10.2337/dci19-0028"
    static let timeInTightRangeSourceURL = "https://doi.org/10.2337/dci24-0058"

    static func tightRange(below: Double, target: Double, above: Double) -> GlucoseReportRangeDistribution {
        GlucoseReportRangeDistribution(
            veryLow: 0,
            low: below,
            target: target,
            high: above,
            veryHigh: 0
        )
    }

    func tightRangeBuckets(usesMgDl: Bool, totalMinutes: Int = 24 * 60) -> [GlucoseReportRangeBucket] {
        makeBuckets(
            distribution: GlucoseRangeDistribution(below: low, inRange: target, above: high),
            totalMinutes: totalMinutes,
            keys: [.low, .tightRange, .high],
            details: [
                rangeLabel(upperMgDl: GlucoseReportClinicalConstants.timeInTightRangeLowMgDl, usesMgDl: usesMgDl),
                rangeLabel(lowerMgDl: GlucoseReportClinicalConstants.timeInTightRangeLowMgDl, upperMgDl: GlucoseReportClinicalConstants.timeInTightRangeHighMgDl, usesMgDl: usesMgDl),
                rangeLabel(lowerMgDl: GlucoseReportClinicalConstants.timeInTightRangeHighMgDl, usesMgDl: usesMgDl)
            ]
        )
    }

    /// Builds all three display buckets together so percentages and daily minutes are apportioned as
    /// one distribution. Calculating either value independently is what previously allowed labels to
    /// total 99/101% and report durations to total 23h59/24h01.
    private func makeBuckets(
        distribution: GlucoseRangeDistribution,
        totalMinutes: Int,
        keys: [GlucoseReportText],
        details: [String]
    ) -> [GlucoseReportRangeBucket] {
        let exactPercentages = distribution.percentages
        let wholePercentages = distribution.wholePercentages
        let minutesPerDay = distribution.allocatedUnits(total: totalMinutes)
        let colors = [GlucoseReportColors.low, GlucoseReportColors.target, GlucoseReportColors.high]

        return exactPercentages.indices.map { index in
            GlucoseReportRangeBucket(
                key: keys[index],
                detail: details[index],
                percentage: exactPercentages[index],
                wholePercentage: wholePercentages[index],
                minutesPerDay: minutesPerDay[index],
                color: colors[index]
            )
        }
    }

    private func rangeLabel(lowerMgDl: Double? = nil, upperMgDl: Double? = nil, usesMgDl: Bool) -> String {
        switch (lowerMgDl, upperMgDl) {
        case (.none, .some(let upperMgDl)):
            return "<\(formattedGlucoseLimit(upperMgDl, usesMgDl: usesMgDl))"
        case (.some(let lowerMgDl), .some(let upperMgDl)):
            return "\(formattedGlucoseLimit(lowerMgDl, usesMgDl: usesMgDl))-\(formattedGlucoseLimit(upperMgDl, usesMgDl: usesMgDl))"
        case (.some(let lowerMgDl), .none):
            return ">\(formattedGlucoseLimit(lowerMgDl, usesMgDl: usesMgDl))"
        case (.none, .none):
            return ""
        }
    }

    private func formattedGlucoseLimit(_ valueMgDl: Double, usesMgDl: Bool) -> String {
        valueMgDl.mgDlToMmolAndToString(mgDl: usesMgDl)
    }
}

struct GlucoseReportRangeBucket: Identifiable {
    let id = UUID()
    let key: GlucoseReportText
    let detail: String
    /// Exact normalized value used for bar geometry and clinical calculations.
    let percentage: Double
    /// Shared largest-remainder result used by every whole-number percentage label.
    let wholePercentage: Int
    /// Shared 1,440-minute allocation used by clinical report duration labels (for the running day
    /// on the Statistics screen, the allocation of the minutes measured so far).
    let minutesPerDay: Int
    let color: Color

    func title(language: GlucoseReportLanguage) -> String {
        language.text(key)
    }
}

struct GlucoseReportAGPPoint: Identifiable {
    let id = UUID()
    let minuteOfDay: Int
    let p5MgDl: Double
    let p25MgDl: Double
    let medianMgDl: Double
    let p75MgDl: Double
    let p95MgDl: Double
}

struct GlucoseReportDailyGlucoseProfile: Identifiable {
    let id = UUID()
    let date: Date
    let points: [GlucoseReportDailyGlucosePoint]
}

struct GlucoseReportDailyGlucosePoint: Identifiable {
    let id = UUID()
    let minuteOfDay: Int
    let valueMgDl: Double
}

struct GlucoseReportDailySummary: Identifiable {
    let id = UUID()
    let date: Date
    let averageMgDl: Double
    let targetPercentage: Double
    let lowPercentage: Double
    let highPercentage: Double
    let sampleCount: Int
    var minimumMgDl = 0.0
    var maximumMgDl = 0.0
    /// Minutes of the day covered by readings (`measuredSeconds`).
    var measuredMinutes = 0
    /// The day's readings in the five bands, and their spread (fork extension, for the PDF report).
    var ranges = GlucoseReportHourRanges()
    var standardDeviationMgDl = 0.0

    /// A reading covers the time until the next one, but at most one five-minute step plus jitter.
    static let maximumReadingGap: TimeInterval = 330

    /// The same for a sensor that gives a reading less often than every five minutes.
    static func readingGap(cadence: TimeInterval) -> TimeInterval {
        max(maximumReadingGap, cadence * 1.1)
    }

    /// Time covered by readings, given oldest first; the last one covers up to `end` at most.
    static func measuredSeconds(dates: [Date], end: Date, maximumGap: TimeInterval = maximumReadingGap) -> TimeInterval {
        var total: TimeInterval = 0
        for index in dates.indices {
            let next = index + 1 < dates.count ? dates[index + 1] : end
            total += min(max(0, next.timeIntervalSince(dates[index])), maximumGap)
        }
        return total
    }
}

/// Colour of a day in the calendar heat grid (Glucy `tirHeatColor`): the in-range colour from 70 %
/// time in range, blending through the high colour at 50 % down to the very-high colour at 25 % and
/// below. Drawn as `blend` at `amount` opacity over `base`.
struct GlucoseReportDayHeat: Equatable {
    enum Tone: Equatable {
        case poor, middle, good
    }

    let base: Tone
    let blend: Tone
    let amount: Double

    static func of(inRangePercent: Double) -> GlucoseReportDayHeat {
        let percent = min(max(inRangePercent, 0), 100)
        if percent >= 70 { return GlucoseReportDayHeat(base: .good, blend: .good, amount: 0) }
        if percent >= 50 { return GlucoseReportDayHeat(base: .middle, blend: .good, amount: (percent - 50) / 20) }
        if percent >= 25 { return GlucoseReportDayHeat(base: .poor, blend: .middle, amount: (percent - 25) / 25) }
        return GlucoseReportDayHeat(base: .poor, blend: .poor, amount: 0)
    }
}

/// One month of the calendar heat grid.
struct GlucoseReportCalendarMonth: Identifiable {
    /// Empty cells before the first shown day, so that it falls under its weekday.
    let leadingBlanks: Int
    /// The month's days in the window, oldest first; never empty.
    let days: [GlucoseReportDailySummary]

    var id: Date { days[0].date }

    /// Splits consecutive days into months, the newest month first.
    static func make(_ summaries: [GlucoseReportDailySummary], calendar: Calendar = .current) -> [GlucoseReportCalendarMonth] {
        var groups = [[GlucoseReportDailySummary]]()
        for summary in summaries.sorted(by: { $0.date < $1.date }) {
            if let previous = groups.last?.last, calendar.isDate(previous.date, equalTo: summary.date, toGranularity: .month) {
                groups[groups.count - 1].append(summary)
            } else {
                groups.append([summary])
            }
        }
        return groups.reversed().map { days in
            let weekday = calendar.component(.weekday, from: days[0].date)
            return GlucoseReportCalendarMonth(leadingBlanks: (weekday - calendar.firstWeekday + 7) % 7, days: days)
        }
    }

    /// Short weekday names starting with the first day of the week.
    static func weekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let first = max(0, min(calendar.firstWeekday - 1, symbols.count - 1))
        return Array(symbols[first...] + symbols[..<first])
    }
}

enum GlucoseReportTrendInterval: String {
    case daily = "Daily"
    case threeDay = "3-day"
    case weekly = "Weekly"
}

struct GlucoseReportTrendPoint: Identifiable {
    let id = UUID()
    let date: Date
    let interval: GlucoseReportTrendInterval
    let averageMgDl: Double
    let coefficientOfVariation: Double
    let averageTDDPerDay: Double?
    let averageCarbsPerDay: Double?
    let sampleCount: Int

    var gmiPercentage: Double {
        GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: averageMgDl)
    }
}

enum GlucoseReportClinicalConstants {
    static let dayStartMinute = 6 * 60
    static let nightStartMinute = 22 * 60

    // International Consensus on Time in Range: Diabetes Care 2019, 42(8), 1593-1603.
    // Source: https://doi.org/10.2337/dci19-0028
    static let veryLowMgDl = 54.0
    static let timeInRangeLowMgDl = 70.0
    static let timeInRangeHighMgDl = 180.0
    static let veryHighMgDl = 250.0

    // Time in Tight Range uses the emerging 70-140 mg/dL clinical definition.
    // Source: https://doi.org/10.2337/dci24-0058
    static let timeInTightRangeLowMgDl = 70.0
    static let timeInTightRangeHighMgDl = 140.0

    // The same consensus targets commonly use >=70% CGM data capture and >=70% TIR.
    static let minimumDataCapturePercentage = 70.0
    static let dailyTimeInRangeTargetPercentage = 70.0
    static let dailyLowTargetPercentage = 4.0
    static let dailyHighTargetPercentage = 25.0

    // CGM coefficient of variation <=36% is the usual threshold for acceptable glycaemic variability.
    // Source: https://doi.org/10.2337/dci19-0028
    static let coefficientOfVariationTargetPercentage = 36.0

    // Most supported CGM systems produce one reading every 5 minutes.
    static let expectedReadingsPerDay = 288
}

enum GlucoseReportClinicalMath {
    // Inverse ADAG equation, Nathan et al., Diabetes Care 2008, 31(8), 1473-1478.
    // Keep the same sample population as GMI and convert units only for display.
    static func estimatedHbA1cPercentage(forAverageMgDl averageMgDl: Double) -> Double {
        averageMgDl > 0 ? (averageMgDl + 46.7) / 28.7 : 0
    }

    static func statisticsPercentage(forAverageMgDl averageMgDl: Double, useHbA1c: Bool) -> Double {
        guard averageMgDl > 0 else { return 0 }
        return useHbA1c ? estimatedHbA1cPercentage(forAverageMgDl: averageMgDl)
            : gmiPercentage(forAverageMgDl: averageMgDl)
    }

    // GMI formula from Bergenstal et al., Diabetes Care 2018, 41(11), 2275-2280.
    // Source: https://doi.org/10.2337/dc18-1581
    static func gmiPercentage(forAverageMgDl averageMgDl: Double) -> Double {
        3.31 + 0.02392 * averageMgDl
    }

    /// Convert the unrounded GMI percentage using the NGSP/IFCC master equation.
    /// Source: https://ngsp.org/ifccngsp.asp
    static func gmiValue(_ percentage: Double, usesIFCC: Bool) -> Double {
        usesIFCC ? (percentage - 2.152) / 0.09148 : percentage
    }

    // Keep the existing percentage bounds; even IFCC bounds give three whole-number axis ticks.
    static func gmiDomain(percentages: [Double], usesIFCC: Bool) -> ClosedRange<Double> {
        let lower: Double
        let upper: Double
        if let minimum = percentages.min(), let maximum = percentages.max() {
            lower = max(4, floor((minimum - 0.2) * 2) / 2)
            upper = max(lower + 1, min(14, ceil((maximum + 0.2) * 2) / 2))
        } else {
            lower = 5
            upper = 10
        }
        guard usesIFCC else { return lower ... upper }
        return (floor(gmiValue(lower, usesIFCC: true) / 2) * 2) ... (ceil(gmiValue(upper, usesIFCC: true) / 2) * 2)
    }
}

enum GlucoseReportAGPDisplayPoints {
    static func smoothedDisplayPoints(from points: [GlucoseReportAGPPoint]) -> [GlucoseReportAGPPoint] {
        // The points stand in the middle of their half hours. Midnight is the same moment at both ends of the chart,
        // so with readings on both sides of it the first and the last half hour are neighbours.
        let sorted = points.sorted { $0.minuteOfDay < $1.minuteOfDay }
        let joinsMidnight = points.count >= 3 && (sorted.first?.minuteOfDay ?? 1440) <= 45 && (sorted.last?.minuteOfDay ?? 0) >= 1395
        var displayPoints = joinsMidnight ? Array(smoothed([sorted[sorted.count - 1]] + sorted + [sorted[0]]).dropFirst().dropLast())
            : smoothed(sorted)
        guard !displayPoints.isEmpty else { return [] }

        if joinsMidnight, displayPoints[0].minuteOfDay > 0 {
            displayPoints.insert(copy(midpoint(displayPoints[displayPoints.count - 1], displayPoints[0]), minuteOfDay: 0), at: 0)
        } else if let first = displayPoints.first, first.minuteOfDay > 0 {
            displayPoints.insert(copy(first, minuteOfDay: 0), at: 0)
        }

        if let last = displayPoints.last, last.minuteOfDay < 1440 {
            let midnightPoint = displayPoints.first { $0.minuteOfDay == 0 } ?? last
            displayPoints.append(copy(midnightPoint, minuteOfDay: 1440))
        }

        return displayPoints
    }

    private static func smoothed(_ points: [GlucoseReportAGPPoint]) -> [GlucoseReportAGPPoint] {
        guard points.count >= 3 else { return points }

        return points.indices.map { index in
            let lowerIndex = max(points.startIndex, index - 1)
            let upperIndex = min(points.index(before: points.endIndex), index + 1)
            let window = Array(points[lowerIndex ... upperIndex])
            let ordered = [
                average(\.p5MgDl, in: window),
                average(\.p25MgDl, in: window),
                average(\.medianMgDl, in: window),
                average(\.p75MgDl, in: window),
                average(\.p95MgDl, in: window)
            ].sorted()

            return GlucoseReportAGPPoint(
                minuteOfDay: points[index].minuteOfDay,
                p5MgDl: ordered[0],
                p25MgDl: ordered[1],
                medianMgDl: ordered[2],
                p75MgDl: ordered[3],
                p95MgDl: ordered[4]
            )
        }
    }

    private static func average(_ keyPath: KeyPath<GlucoseReportAGPPoint, Double>, in points: [GlucoseReportAGPPoint]) -> Double {
        points.map { $0[keyPath: keyPath] }.reduce(0, +) / Double(points.count)
    }

    private static func midpoint(_ one: GlucoseReportAGPPoint, _ other: GlucoseReportAGPPoint) -> GlucoseReportAGPPoint {
        GlucoseReportAGPPoint(
            minuteOfDay: 0,
            p5MgDl: (one.p5MgDl + other.p5MgDl) / 2,
            p25MgDl: (one.p25MgDl + other.p25MgDl) / 2,
            medianMgDl: (one.medianMgDl + other.medianMgDl) / 2,
            p75MgDl: (one.p75MgDl + other.p75MgDl) / 2,
            p95MgDl: (one.p95MgDl + other.p95MgDl) / 2
        )
    }

    private static func copy(_ point: GlucoseReportAGPPoint, minuteOfDay: Int) -> GlucoseReportAGPPoint {
        GlucoseReportAGPPoint(
            minuteOfDay: minuteOfDay,
            p5MgDl: point.p5MgDl,
            p25MgDl: point.p25MgDl,
            medianMgDl: point.medianMgDl,
            p75MgDl: point.p75MgDl,
            p95MgDl: point.p95MgDl
        )
    }
}

enum GlucoseReportText {
    case continuousGlucoseMonitoringReport
    case generatedFormat
    case patient
    case patientID
    case dateRange
    case units
    case timeInRange
    case timeInTightRange
    case low
    case inRange
    case tightRange
    case high
    case timeInRangeSource
    case timeInTightRangeSource
    case ambulatoryGlucoseProfile
    case insufficientAGPData
    case averageGlucose
    case consensusEstimate
    case targetLessThanOrEqual
    case targetGreaterThanOrEqual
    case targetLessThan
    case readings
    case timeBelowRange
    case timeAboveRange
    case dailyPatternSummary
    case bestTIR
    case lowestAverage
    case highestAverage
    case trendAnalysis
    case gmi
    case lowerIsGenerallyBetter
    case cv
    case daily
    case threeDay
    case weekly
    case insufficientData
    case gmiFootnote
    case cgmSystemAndReportQuality
    case cgmSource
    case storedCGMReadings
    case sensorsInPeriod
    case averageSensorDurationFormat
    case calibrations
    case firstReading
    case lastReading
    case dataCapture
    case automatedInsulinDelivery
    case aidSystem
    case pump
    case loopingTime
    case averageTDD
    case averageCarbs
    case pumpSuspension
    case reservoir
    case battery
    case loopingOverview
    case scheduledBasalProfile
    case basalProfile
    case tempBasalDelta
    case scheduledBasal
    case deliveredBasal
    case profile
    case carbRatio
    case sensitivity
    case loopalyzerPeriodFormat
    case loopalyzerFootnote
    case careLinkCarbChartTitle
    case reportInterpretationNote
    case footerGeneratedFormat
    case pageFormat
    case periodReportFormat

    var english: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Continuous Glucose Monitoring Report"
        case .generatedFormat: return "Generated %@"
        case .patient: return "Patient"
        case .patientID: return "Patient ID"
        case .dateRange: return "Date Range"
        case .units: return "Units"
        case .timeInRange: return "Time in Range"
        case .timeInTightRange: return "Time in Tight Range"
        case .low: return "Low"
        case .inRange: return "In Range"
        case .tightRange: return "Tight Range"
        case .high: return "High"
        case .timeInRangeSource: return "Limits: International Consensus on Time in Range"
        case .timeInTightRangeSource: return "Limits: Time in tight range clinical definition"
        case .ambulatoryGlucoseProfile: return "Ambulatory Glucose Profile"
        case .insufficientAGPData: return "Insufficient data for AGP percentile chart"
        case .averageGlucose: return "Average Glucose"
        case .consensusEstimate: return "consensus estimate"
        case .targetLessThanOrEqual: return "target <=%@"
        case .targetGreaterThanOrEqual: return "target >=%@"
        case .targetLessThan: return "target <%@"
        case .readings: return "Readings"
        case .timeBelowRange: return "Time Below Range"
        case .timeAboveRange: return "Time Above Range"
        case .dailyPatternSummary: return "Daily Pattern Summary"
        case .bestTIR: return "Best TIR"
        case .lowestAverage: return "Lowest Avg"
        case .highestAverage: return "Highest Avg"
        case .trendAnalysis: return "Trend Analysis"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Lower is generally better"
        case .cv: return "CV"
        case .daily: return "Daily"
        case .threeDay: return "3-day"
        case .weekly: return "Weekly"
        case .insufficientData: return "Insufficient data"
        case .gmiFootnote: return "GMI is CGM-derived and should be interpreted as an estimate, not a laboratory HbA1c result."
        case .cgmSystemAndReportQuality: return "CGM System and Report Quality"
        case .cgmSource: return "Data Source"
        case .storedCGMReadings: return "Stored CGM readings"
        case .sensorsInPeriod: return "Sensors in Period"
        case .averageSensorDurationFormat: return "average %@ per sensor"
        case .calibrations: return "Calibrations"
        case .firstReading: return "First Reading"
        case .lastReading: return "Last Reading"
        case .dataCapture: return "Data Capture"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "System"
        case .pump: return "Pump"
        case .loopingTime: return "Looping Success"
        case .averageTDD: return "Average TDD"
        case .averageCarbs: return "Average Carbs"
        case .pumpSuspension: return "Pump Suspension"
        case .reservoir: return "Reservoir"
        case .battery: return "Battery"
        case .loopingOverview: return "Looping Overview"
        case .scheduledBasalProfile: return "Scheduled Basal Profile"
        case .basalProfile: return "Basal Profile"
        case .tempBasalDelta: return "Temp Basal Delta"
        case .scheduledBasal: return "Scheduled Basal"
        case .deliveredBasal: return "Delivered Basal"
        case .profile: return "Profile"
        case .carbRatio: return "Carb ratio"
        case .sensitivity: return "Sensitivity"
        case .loopalyzerPeriodFormat: return "Last %d Days"
        case .loopalyzerFootnote: return "Loopalyzer-style view inspired by Nightscout reports. Multi-day averages can flatten meal and correction responses, so the selected analysis period is limited to 3 days. For more in-depth analysis, use the Loopalyzer function in Nightscout."
        case .careLinkCarbChartTitle: return "Carbs entered. CareLink does not provide COB."
        case .reportInterpretationNote: return "This report summarizes stored CGM readings for clinical review. It is not a real-time treatment display and should be interpreted with the user's care team."
        case .footerGeneratedFormat: return "Generated by %@ (%@) from locally stored CGM data."
        case .pageFormat: return "Page %d of %d"
        case .periodReportFormat: return "%d-day report"
        }
    }

    var spanish: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Informe de Monitorización Continua de Glucosa"
        case .generatedFormat: return "Generado %@"
        case .patient: return "Paciente"
        case .patientID: return "ID del paciente"
        case .dateRange: return "Periodo"
        case .units: return "Unidades"
        case .timeInRange: return "Tiempo en Rango"
        case .timeInTightRange: return "Tiempo en Rango Estrecho"
        case .low: return "Bajo"
        case .inRange: return "En Rango"
        case .tightRange: return "Rango Estrecho"
        case .high: return "Alto"
        case .timeInRangeSource: return "Límites: Consenso internacional sobre tiempo en rango"
        case .timeInTightRangeSource: return "Límites: definición clínica de tiempo en rango estrecho"
        case .ambulatoryGlucoseProfile: return "Perfil Ambulatorio de Glucosa"
        case .insufficientAGPData: return "Datos insuficientes para el gráfico percentil AGP"
        case .averageGlucose: return "Glucosa Media"
        case .consensusEstimate: return "estimación de consenso"
        case .targetLessThanOrEqual: return "objetivo <=%@"
        case .targetGreaterThanOrEqual: return "objetivo >=%@"
        case .targetLessThan: return "objetivo <%@"
        case .readings: return "Lecturas"
        case .timeBelowRange: return "Tiempo Bajo Rango"
        case .timeAboveRange: return "Tiempo Sobre Rango"
        case .dailyPatternSummary: return "Resumen del Patrón Diario"
        case .bestTIR: return "Mejor TIR"
        case .lowestAverage: return "Media Mínima"
        case .highestAverage: return "Media Máxima"
        case .trendAnalysis: return "Análisis de Tendencias"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Más bajo suele ser mejor"
        case .cv: return "CV"
        case .daily: return "Diario"
        case .threeDay: return "Cada 3 días"
        case .weekly: return "Semanal"
        case .insufficientData: return "Datos insuficientes"
        case .gmiFootnote: return "El GMI se deriva de la MCG y debe interpretarse como una estimación, no como un resultado de HbA1c de laboratorio."
        case .cgmSystemAndReportQuality: return "Sistema MCG y Calidad del Informe"
        case .cgmSource: return "Fuente de Datos"
        case .storedCGMReadings: return "Lecturas MCG almacenadas"
        case .sensorsInPeriod: return "Sensores en el Periodo"
        case .averageSensorDurationFormat: return "media %@ por sensor"
        case .calibrations: return "Calibraciones"
        case .firstReading: return "Primera Lectura"
        case .lastReading: return "Última Lectura"
        case .dataCapture: return "Captura de Datos"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "Sistema"
        case .pump: return "Bomba"
        case .loopingTime: return "Éxito de bucle"
        case .averageTDD: return "TDD Media"
        case .averageCarbs: return "Carbohidratos Medios"
        case .pumpSuspension: return "Suspensión de Bomba"
        case .reservoir: return "Reservorio"
        case .battery: return "Batería"
        case .loopingOverview: return "Resumen del bucle"
        case .scheduledBasalProfile: return "Perfil Basal Programado"
        case .basalProfile: return "Perfil Basal"
        case .tempBasalDelta: return "Delta Basal Temporal"
        case .scheduledBasal: return "Basal Programada"
        case .deliveredBasal: return "Basal Administrada"
        case .profile: return "Perfil"
        case .carbRatio: return "Ratio de carbohidratos"
        case .sensitivity: return "Sensibilidad"
        case .loopalyzerPeriodFormat: return "Últimos %d días"
        case .loopalyzerFootnote: return "Vista tipo Loopalyzer inspirada en los informes de Nightscout. Las medias de varios días pueden aplanar las respuestas a comidas y correcciones, por lo que el periodo de análisis seleccionado se limita a 3 días. Para un análisis más detallado, usa la función Loopalyzer de Nightscout."
        case .careLinkCarbChartTitle: return "Carbohidratos registrados. CareLink no proporciona COB."
        case .reportInterpretationNote: return "Este informe resume lecturas MCG almacenadas para revisión clínica. No es una pantalla de tratamiento en tiempo real y debe interpretarse con el equipo médico del usuario."
        case .footerGeneratedFormat: return "Generado por %@ (%@) a partir de datos MCG almacenados localmente."
        case .pageFormat: return "Página %d de %d"
        case .periodReportFormat: return "Informe de %d días"
        }
    }

    var french: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Rapport de Surveillance Continue du Glucose"
        case .generatedFormat: return "Généré %@"
        case .patient: return "Patient"
        case .patientID: return "ID du patient"
        case .dateRange: return "Période"
        case .units: return "Unités"
        case .timeInRange: return "Temps dans la Cible"
        case .timeInTightRange: return "Temps dans la Cible Stricte"
        case .low: return "Bas"
        case .inRange: return "Dans la Cible"
        case .tightRange: return "Cible Stricte"
        case .high: return "Élevé"
        case .timeInRangeSource: return "Limites : consensus international sur le temps dans la cible"
        case .timeInTightRangeSource: return "Limites : définition clinique du temps dans la cible stricte"
        case .ambulatoryGlucoseProfile: return "Profil Ambulatoire du Glucose"
        case .insufficientAGPData: return "Données insuffisantes pour le graphique percentile AGP"
        case .averageGlucose: return "Glucose Moyen"
        case .consensusEstimate: return "estimation consensuelle"
        case .targetLessThanOrEqual: return "objectif <=%@"
        case .targetGreaterThanOrEqual: return "objectif >=%@"
        case .targetLessThan: return "objectif <%@"
        case .readings: return "Lectures"
        case .timeBelowRange: return "Temps sous la Cible"
        case .timeAboveRange: return "Temps au-dessus de la Cible"
        case .dailyPatternSummary: return "Résumé du Profil Quotidien"
        case .bestTIR: return "Meilleur TIR"
        case .lowestAverage: return "Moy. la plus basse"
        case .highestAverage: return "Moy. la plus haute"
        case .trendAnalysis: return "Analyse des Tendances"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Plus bas est généralement meilleur"
        case .cv: return "CV"
        case .daily: return "Quotidien"
        case .threeDay: return "Tous les 3 jours"
        case .weekly: return "Hebdomadaire"
        case .insufficientData: return "Données insuffisantes"
        case .gmiFootnote: return "Le GMI est dérivé de la MCG et doit être interprété comme une estimation, pas comme un résultat d'HbA1c de laboratoire."
        case .cgmSystemAndReportQuality: return "Système MCG et Qualité du Rapport"
        case .cgmSource: return "Source des Données"
        case .storedCGMReadings: return "Lectures MCG stockées"
        case .sensorsInPeriod: return "Capteurs sur la Période"
        case .averageSensorDurationFormat: return "moyenne %@ par capteur"
        case .calibrations: return "Étalonnages"
        case .firstReading: return "Première Lecture"
        case .lastReading: return "Dernière Lecture"
        case .dataCapture: return "Capture des Données"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "Système"
        case .pump: return "Pompe"
        case .loopingTime: return "Succès de boucle"
        case .averageTDD: return "TDD Moyenne"
        case .averageCarbs: return "Glucides Moyens"
        case .pumpSuspension: return "Suspension Pompe"
        case .reservoir: return "Réservoir"
        case .battery: return "Batterie"
        case .loopingOverview: return "Vue d’ensemble du bouclage"
        case .scheduledBasalProfile: return "Profil basal programmé"
        case .basalProfile: return "Profil basal"
        case .tempBasalDelta: return "Delta basal temporaire"
        case .scheduledBasal: return "Basal Programmé"
        case .deliveredBasal: return "Basal Administré"
        case .profile: return "Profil"
        case .carbRatio: return "Ratio glucides"
        case .sensitivity: return "Sensibilité"
        case .loopalyzerPeriodFormat: return "Derniers %d jours"
        case .loopalyzerFootnote: return "Vue de type Loopalyzer inspirée des rapports Nightscout. Les moyennes sur plusieurs jours peuvent lisser les réponses aux repas et corrections, la période d’analyse sélectionnée est donc limitée à 3 jours. Pour une analyse plus approfondie, utilisez la fonction Loopalyzer de Nightscout."
        case .careLinkCarbChartTitle: return "Glucides enregistrés. CareLink ne fournit pas le COB."
        case .reportInterpretationNote: return "Ce rapport résume les lectures MCG stockées pour examen clinique. Il ne s'agit pas d'un affichage de traitement en temps réel et il doit être interprété avec l'équipe soignante de l'utilisateur."
        case .footerGeneratedFormat: return "Généré par %@ (%@) à partir de données MCG stockées localement."
        case .pageFormat: return "Page %d sur %d"
        case .periodReportFormat: return "Rapport de %d jours"
        }
    }

    var dutch: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Rapport Continue Glucosemonitoring"
        case .generatedFormat: return "Gegenereerd %@"
        case .patient: return "Patiënt"
        case .patientID: return "Patiënt-ID"
        case .dateRange: return "Periode"
        case .units: return "Eenheden"
        case .timeInRange: return "Tijd binnen Bereik"
        case .timeInTightRange: return "Tijd binnen Strak Bereik"
        case .low: return "Laag"
        case .inRange: return "Binnen Bereik"
        case .tightRange: return "Strak Bereik"
        case .high: return "Hoog"
        case .timeInRangeSource: return "Limieten: internationale consensus over tijd binnen bereik"
        case .timeInTightRangeSource: return "Limieten: klinische definitie van tijd binnen strak bereik"
        case .ambulatoryGlucoseProfile: return "Ambulant Glucoseprofiel"
        case .insufficientAGPData: return "Onvoldoende gegevens voor AGP-percentielgrafiek"
        case .averageGlucose: return "Gemiddelde Glucose"
        case .consensusEstimate: return "consensusschatting"
        case .targetLessThanOrEqual: return "doel <=%@"
        case .targetGreaterThanOrEqual: return "doel >=%@"
        case .targetLessThan: return "doel <%@"
        case .readings: return "Metingen"
        case .timeBelowRange: return "Tijd onder Bereik"
        case .timeAboveRange: return "Tijd boven Bereik"
        case .dailyPatternSummary: return "Samenvatting Dagpatroon"
        case .bestTIR: return "Beste TIR"
        case .lowestAverage: return "Laagste Gem."
        case .highestAverage: return "Hoogste Gem."
        case .trendAnalysis: return "Trendanalyse"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Lager is meestal beter"
        case .cv: return "CV"
        case .daily: return "Dagelijks"
        case .threeDay: return "Elke 3 dagen"
        case .weekly: return "Wekelijks"
        case .insufficientData: return "Onvoldoende gegevens"
        case .gmiFootnote: return "GMI is afgeleid van CGM en moet worden geïnterpreteerd als een schatting, niet als een laboratorium-HbA1c-resultaat."
        case .cgmSystemAndReportQuality: return "CGM-systeem en Rapportkwaliteit"
        case .cgmSource: return "Gegevensbron"
        case .storedCGMReadings: return "Opgeslagen CGM-metingen"
        case .sensorsInPeriod: return "Sensoren in Periode"
        case .averageSensorDurationFormat: return "gemiddeld %@ per sensor"
        case .calibrations: return "Kalibraties"
        case .firstReading: return "Eerste Meting"
        case .lastReading: return "Laatste Meting"
        case .dataCapture: return "Gegevensdekking"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "Systeem"
        case .pump: return "Pomp"
        case .loopingTime: return "Loop-succes"
        case .averageTDD: return "Gem. TDD"
        case .averageCarbs: return "Gem. Koolhydraten"
        case .pumpSuspension: return "Pompstop"
        case .reservoir: return "Reservoir"
        case .battery: return "Batterij"
        case .loopingOverview: return "Loop-overzicht"
        case .scheduledBasalProfile: return "Gepland basaalprofiel"
        case .basalProfile: return "Basaalprofiel"
        case .tempBasalDelta: return "Tijdelijke basaal-delta"
        case .scheduledBasal: return "Geplande Basaal"
        case .deliveredBasal: return "Toegediende Basaal"
        case .profile: return "Profiel"
        case .carbRatio: return "Koolhydraatratio"
        case .sensitivity: return "Gevoeligheid"
        case .loopalyzerPeriodFormat: return "Laatste %d dagen"
        case .loopalyzerFootnote: return "Loopalyzer-achtige weergave geïnspireerd op Nightscout-rapporten. Meerdaagse gemiddelden kunnen reacties op maaltijden en correcties afvlakken, daarom is de geselecteerde analyseperiode beperkt tot 3 dagen. Gebruik voor een uitgebreidere analyse de Loopalyzer-functie in Nightscout."
        case .careLinkCarbChartTitle: return "Koolhydraten ingevoerd. CareLink levert geen COB."
        case .reportInterpretationNote: return "Dit rapport vat opgeslagen CGM-metingen samen voor klinische beoordeling. Het is geen realtime behandelweergave en moet samen met het zorgteam van de gebruiker worden geïnterpreteerd."
        case .footerGeneratedFormat: return "Gegenereerd door %@ (%@) op basis van lokaal opgeslagen CGM-gegevens."
        case .pageFormat: return "Pagina %d van %d"
        case .periodReportFormat: return "%d-daags rapport"
        }
    }

    var german: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Bericht zur Kontinuierlichen Glukosemessung"
        case .generatedFormat: return "Erstellt %@"
        case .patient: return "Patient"
        case .patientID: return "Patienten-ID"
        case .dateRange: return "Zeitraum"
        case .units: return "Einheiten"
        case .timeInRange: return "Zeit im Zielbereich"
        case .timeInTightRange: return "Zeit im Engen Zielbereich"
        case .low: return "Niedrig"
        case .inRange: return "Im Zielbereich"
        case .tightRange: return "Enger Zielbereich"
        case .high: return "Hoch"
        case .timeInRangeSource: return "Grenzwerte: internationaler Konsens zur Zeit im Zielbereich"
        case .timeInTightRangeSource: return "Grenzwerte: klinische Definition der Zeit im engen Zielbereich"
        case .ambulatoryGlucoseProfile: return "Ambulantes Glukoseprofil"
        case .insufficientAGPData: return "Nicht genügend Daten für das AGP-Perzentildiagramm"
        case .averageGlucose: return "Durchschnittsglukose"
        case .consensusEstimate: return "Konsensschätzung"
        case .targetLessThanOrEqual: return "Ziel <=%@"
        case .targetGreaterThanOrEqual: return "Ziel >=%@"
        case .targetLessThan: return "Ziel <%@"
        case .readings: return "Messwerte"
        case .timeBelowRange: return "Zeit unter Zielbereich"
        case .timeAboveRange: return "Zeit über Zielbereich"
        case .dailyPatternSummary: return "Zusammenfassung Tagesmuster"
        case .bestTIR: return "Beste TIR"
        case .lowestAverage: return "Niedrigster Ø"
        case .highestAverage: return "Höchster Ø"
        case .trendAnalysis: return "Trendanalyse"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Niedriger ist im Allgemeinen besser"
        case .cv: return "CV"
        case .daily: return "Täglich"
        case .threeDay: return "Alle 3 Tage"
        case .weekly: return "Wöchentlich"
        case .insufficientData: return "Nicht genügend Daten"
        case .gmiFootnote: return "GMI wird aus CGM-Daten abgeleitet und sollte als Schätzung interpretiert werden, nicht als Labor-HbA1c-Ergebnis."
        case .cgmSystemAndReportQuality: return "CGM-System und Berichtsqualität"
        case .cgmSource: return "Datenquelle"
        case .storedCGMReadings: return "Gespeicherte CGM-Messwerte"
        case .sensorsInPeriod: return "Sensoren im Zeitraum"
        case .averageSensorDurationFormat: return "durchschnittlich %@ pro Sensor"
        case .calibrations: return "Kalibrierungen"
        case .firstReading: return "Erster Messwert"
        case .lastReading: return "Letzter Messwert"
        case .dataCapture: return "Datenerfassung"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "System"
        case .pump: return "Pumpe"
        case .loopingTime: return "Loop-Erfolg"
        case .averageTDD: return "Durchschn. TDD"
        case .averageCarbs: return "Durchschn. Kohlenhydrate"
        case .pumpSuspension: return "Pumpenstopp"
        case .reservoir: return "Reservoir"
        case .battery: return "Batterie"
        case .loopingOverview: return "Loop-Übersicht"
        case .scheduledBasalProfile: return "Geplantes Basalprofil"
        case .basalProfile: return "Basalprofil"
        case .tempBasalDelta: return "Temporäre Basal-Differenz"
        case .scheduledBasal: return "Geplante Basalrate"
        case .deliveredBasal: return "Abgegebene Basalrate"
        case .profile: return "Profil"
        case .carbRatio: return "Kohlenhydratfaktor"
        case .sensitivity: return "Insulinsensitivität"
        case .loopalyzerPeriodFormat: return "Letzte %d Tage"
        case .loopalyzerFootnote: return "Loopalyzer-ähnliche Ansicht, inspiriert von Nightscout-Berichten. Mehrtagesmittel können Mahlzeiten- und Korrekturreaktionen abflachen, daher ist der gewählte Analysezeitraum auf 3 Tage begrenzt. Verwenden Sie für eine ausführlichere Analyse die Loopalyzer-Funktion in Nightscout."
        case .careLinkCarbChartTitle: return "Kohlenhydrate eingegeben. CareLink liefert keinen COB-Wert."
        case .reportInterpretationNote: return "Dieser Bericht fasst gespeicherte CGM-Messwerte zur klinischen Beurteilung zusammen. Er ist keine Echtzeit-Behandlungsanzeige und sollte mit dem Behandlungsteam des Benutzers interpretiert werden."
        case .footerGeneratedFormat: return "Erstellt von %@ (%@) aus lokal gespeicherten CGM-Daten."
        case .pageFormat: return "Seite %d von %d"
        case .periodReportFormat: return "%d-Tage-Bericht"
        }
    }

    var italian: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Report di Monitoraggio Continuo del Glucosio"
        case .generatedFormat: return "Generato %@"
        case .patient: return "Paziente"
        case .patientID: return "ID paziente"
        case .dateRange: return "Periodo"
        case .units: return "Unità"
        case .timeInRange: return "Tempo nell'Intervallo"
        case .timeInTightRange: return "Tempo nell'Intervallo Stretto"
        case .low: return "Basso"
        case .inRange: return "Nell'Intervallo"
        case .tightRange: return "Intervallo Stretto"
        case .high: return "Alto"
        case .timeInRangeSource: return "Limiti: consenso internazionale sul tempo nell'intervallo"
        case .timeInTightRangeSource: return "Limiti: definizione clinica del tempo nell'intervallo stretto"
        case .ambulatoryGlucoseProfile: return "Profilo Ambulatoriale del Glucosio"
        case .insufficientAGPData: return "Dati insufficienti per il grafico percentile AGP"
        case .averageGlucose: return "Glucosio Medio"
        case .consensusEstimate: return "stima di consenso"
        case .targetLessThanOrEqual: return "obiettivo <=%@"
        case .targetGreaterThanOrEqual: return "obiettivo >=%@"
        case .targetLessThan: return "obiettivo <%@"
        case .readings: return "Letture"
        case .timeBelowRange: return "Tempo sotto Intervallo"
        case .timeAboveRange: return "Tempo sopra Intervallo"
        case .dailyPatternSummary: return "Riepilogo Andamento Giornaliero"
        case .bestTIR: return "Miglior TIR"
        case .lowestAverage: return "Media Minima"
        case .highestAverage: return "Media Massima"
        case .trendAnalysis: return "Analisi delle Tendenze"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Più basso è generalmente meglio"
        case .cv: return "CV"
        case .daily: return "Giornaliero"
        case .threeDay: return "Ogni 3 giorni"
        case .weekly: return "Settimanale"
        case .insufficientData: return "Dati insufficienti"
        case .gmiFootnote: return "Il GMI deriva dal CGM e deve essere interpretato come una stima, non come un risultato HbA1c di laboratorio."
        case .cgmSystemAndReportQuality: return "Sistema CGM e Qualità del Report"
        case .cgmSource: return "Fonte Dati"
        case .storedCGMReadings: return "Letture CGM memorizzate"
        case .sensorsInPeriod: return "Sensori nel Periodo"
        case .averageSensorDurationFormat: return "media %@ per sensore"
        case .calibrations: return "Calibrazioni"
        case .firstReading: return "Prima Lettura"
        case .lastReading: return "Ultima Lettura"
        case .dataCapture: return "Acquisizione Dati"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "Sistema"
        case .pump: return "Microinfusore"
        case .loopingTime: return "Successo loop"
        case .averageTDD: return "TDD Media"
        case .averageCarbs: return "Carboidrati Medi"
        case .pumpSuspension: return "Sospensione Pompa"
        case .reservoir: return "Serbatoio"
        case .battery: return "Batteria"
        case .loopingOverview: return "Panoramica del loop"
        case .scheduledBasalProfile: return "Profilo basale programmato"
        case .basalProfile: return "Profilo basale"
        case .tempBasalDelta: return "Delta basale temporanea"
        case .scheduledBasal: return "Basale Programmata"
        case .deliveredBasal: return "Basale Erogata"
        case .profile: return "Profilo"
        case .carbRatio: return "Rapporto carboidrati"
        case .sensitivity: return "Sensibilità"
        case .loopalyzerPeriodFormat: return "Ultimi %d giorni"
        case .loopalyzerFootnote: return "Vista in stile Loopalyzer ispirata ai report Nightscout. Le medie su più giorni possono appiattire le risposte a pasti e correzioni, quindi il periodo di analisi selezionato è limitato a 3 giorni. Per un'analisi più approfondita, usa la funzione Loopalyzer di Nightscout."
        case .careLinkCarbChartTitle: return "Carboidrati inseriti. CareLink non fornisce il COB."
        case .reportInterpretationNote: return "Questo report riassume le letture CGM memorizzate per revisione clinica. Non è una visualizzazione terapeutica in tempo reale e deve essere interpretato con il team sanitario dell'utente."
        case .footerGeneratedFormat: return "Generato da %@ (%@) da dati CGM memorizzati localmente."
        case .pageFormat: return "Pagina %d di %d"
        case .periodReportFormat: return "Report di %d giorni"
        }
    }

    var portuguese: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Relatório de Monitorização Contínua da Glicose"
        case .generatedFormat: return "Gerado %@"
        case .patient: return "Paciente"
        case .patientID: return "ID do paciente"
        case .dateRange: return "Período"
        case .units: return "Unidades"
        case .timeInRange: return "Tempo no Intervalo"
        case .timeInTightRange: return "Tempo no Intervalo Estrito"
        case .low: return "Baixo"
        case .inRange: return "No Intervalo"
        case .tightRange: return "Intervalo Estrito"
        case .high: return "Alto"
        case .timeInRangeSource: return "Limites: consenso internacional sobre tempo no intervalo"
        case .timeInTightRangeSource: return "Limites: definição clínica de tempo no intervalo estrito"
        case .ambulatoryGlucoseProfile: return "Perfil Ambulatorial da Glicose"
        case .insufficientAGPData: return "Dados insuficientes para o gráfico percentil AGP"
        case .averageGlucose: return "Glicose Média"
        case .consensusEstimate: return "estimativa de consenso"
        case .targetLessThanOrEqual: return "alvo <=%@"
        case .targetGreaterThanOrEqual: return "alvo >=%@"
        case .targetLessThan: return "alvo <%@"
        case .readings: return "Leituras"
        case .timeBelowRange: return "Tempo Abaixo do Intervalo"
        case .timeAboveRange: return "Tempo Acima do Intervalo"
        case .dailyPatternSummary: return "Resumo do Padrão Diário"
        case .bestTIR: return "Melhor TIR"
        case .lowestAverage: return "Média Mínima"
        case .highestAverage: return "Média Máxima"
        case .trendAnalysis: return "Análise de Tendências"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Mais baixo é geralmente melhor"
        case .cv: return "CV"
        case .daily: return "Diário"
        case .threeDay: return "A cada 3 dias"
        case .weekly: return "Semanal"
        case .insufficientData: return "Dados insuficientes"
        case .gmiFootnote: return "O GMI é derivado da MCG e deve ser interpretado como uma estimativa, não como um resultado laboratorial de HbA1c."
        case .cgmSystemAndReportQuality: return "Sistema MCG e Qualidade do Relatório"
        case .cgmSource: return "Fonte de Dados"
        case .storedCGMReadings: return "Leituras MCG armazenadas"
        case .sensorsInPeriod: return "Sensores no Período"
        case .averageSensorDurationFormat: return "média %@ por sensor"
        case .calibrations: return "Calibrações"
        case .firstReading: return "Primeira Leitura"
        case .lastReading: return "Última Leitura"
        case .dataCapture: return "Captura de Dados"
        case .automatedInsulinDelivery: return "OS-AID/Looping Data"
        case .aidSystem: return "Sistema"
        case .pump: return "Bomba"
        case .loopingTime: return "Sucesso do loop"
        case .averageTDD: return "TDD Média"
        case .averageCarbs: return "Hidratos Médios"
        case .pumpSuspension: return "Suspensão da Bomba"
        case .reservoir: return "Reservatório"
        case .battery: return "Bateria"
        case .loopingOverview: return "Visão geral do loop"
        case .scheduledBasalProfile: return "Perfil basal programado"
        case .basalProfile: return "Perfil basal"
        case .tempBasalDelta: return "Delta basal temporária"
        case .scheduledBasal: return "Basal Programada"
        case .deliveredBasal: return "Basal Administrada"
        case .profile: return "Perfil"
        case .carbRatio: return "Rácio hidratos"
        case .sensitivity: return "Sensibilidade"
        case .loopalyzerPeriodFormat: return "Últimos %d dias"
        case .loopalyzerFootnote: return "Vista ao estilo Loopalyzer inspirada nos relatórios Nightscout. Médias de vários dias podem atenuar respostas a refeições e correções, por isso o período de análise selecionado está limitado a 3 dias. Para uma análise mais aprofundada, utilize a função Loopalyzer do Nightscout."
        case .careLinkCarbChartTitle: return "Hidratos registados. O CareLink não fornece COB."
        case .reportInterpretationNote: return "Este relatório resume leituras MCG armazenadas para revisão clínica. Não é uma visualização de tratamento em tempo real e deve ser interpretado com a equipa clínica do utilizador."
        case .footerGeneratedFormat: return "Gerado por %@ (%@) a partir de dados MCG armazenados localmente."
        case .pageFormat: return "Página %d de %d"
        case .periodReportFormat: return "Relatório de %d dias"
        }
    }

    var ukrainian: String {
        switch self {
        case .continuousGlucoseMonitoringReport: return "Звіт безперервного моніторингу глюкози"
        case .generatedFormat: return "Створено %@"
        case .patient: return "Пацієнт"
        case .patientID: return "ID пацієнта"
        case .dateRange: return "Період"
        case .units: return "Одиниці"
        case .timeInRange: return "Час у діапазоні"
        case .timeInTightRange: return "Час у вузькому діапазоні"
        case .low: return "Низько"
        case .inRange: return "У діапазоні"
        case .tightRange: return "Вузький діапазон"
        case .high: return "Високо"
        case .timeInRangeSource: return "Межі: міжнародний консенсус щодо часу в діапазоні"
        case .timeInTightRangeSource: return "Межі: клінічне визначення часу у вузькому діапазоні"
        case .ambulatoryGlucoseProfile: return "Амбулаторний профіль глюкози"
        case .insufficientAGPData: return "Недостатньо даних для графіка перцентилів AGP"
        case .averageGlucose: return "Середня глюкоза"
        case .consensusEstimate: return "консенсусна оцінка"
        case .targetLessThanOrEqual: return "ціль <=%@"
        case .targetGreaterThanOrEqual: return "ціль >=%@"
        case .targetLessThan: return "ціль <%@"
        case .readings: return "Показники"
        case .timeBelowRange: return "Час нижче діапазону"
        case .timeAboveRange: return "Час вище діапазону"
        case .dailyPatternSummary: return "Підсумок добового профілю"
        case .bestTIR: return "Найкращий TIR"
        case .lowestAverage: return "Найнижче сер."
        case .highestAverage: return "Найвище сер."
        case .trendAnalysis: return "Аналіз тенденцій"
        case .gmi: return "GMI"
        case .lowerIsGenerallyBetter: return "Зазвичай що нижче, то краще"
        case .cv: return "КВ"
        case .daily: return "Щодня"
        case .threeDay: return "3 дні"
        case .weekly: return "Щотижня"
        case .insufficientData: return "Недостатньо даних"
        case .gmiFootnote: return "GMI розраховано за даними CGM; його слід тлумачити як оцінку, а не як лабораторний результат HbA1c."
        case .cgmSystemAndReportQuality: return "Система CGM і якість звіту"
        case .cgmSource: return "Джерело даних"
        case .storedCGMReadings: return "Збережені показники CGM"
        case .sensorsInPeriod: return "Сенсорів за період"
        case .averageSensorDurationFormat: return "у середньому %@ на сенсор"
        case .calibrations: return "Калібрування"
        case .firstReading: return "Перший показник"
        case .lastReading: return "Останній показник"
        case .dataCapture: return "Повнота даних"
        case .automatedInsulinDelivery: return "Дані OS-AID/циклу"
        case .aidSystem: return "Система"
        case .pump: return "Помпа"
        case .loopingTime: return "Успішність циклу"
        case .averageTDD: return "Середня добова доза"
        case .averageCarbs: return "Середні вуглеводи"
        case .pumpSuspension: return "Зупинка помпи"
        case .reservoir: return "Резервуар"
        case .battery: return "Батарея"
        case .loopingOverview: return "Огляд циклу"
        case .scheduledBasalProfile: return "Запланований базальний профіль"
        case .basalProfile: return "Базальний профіль"
        case .tempBasalDelta: return "Зміна тимчасового базалу"
        case .scheduledBasal: return "Запланований базал"
        case .deliveredBasal: return "Введений базал"
        case .profile: return "Профіль"
        case .carbRatio: return "Вуглеводний коефіцієнт"
        case .sensitivity: return "Чутливість до інсуліну"
        case .loopalyzerPeriodFormat: return "Останні %d дн."
        case .loopalyzerFootnote: return "Подання в стилі Loopalyzer за мотивами звітів Nightscout. Середні за кілька днів можуть згладжувати реакції на їжу та корекції, тому період аналізу обмежено 3 днями. Для глибшого аналізу скористайтеся функцією Loopalyzer у Nightscout."
        case .careLinkCarbChartTitle: return "Введені вуглеводи. CareLink не надає COB."
        case .reportInterpretationNote: return "Цей звіт підсумовує збережені показники CGM для клінічного огляду. Це не відображення лікування в реальному часі; тлумачити його слід разом із лікарями користувача."
        case .footerGeneratedFormat: return "Створено %@ (%@) з даних CGM, збережених на пристрої."
        case .pageFormat: return "Сторінка %d з %d"
        case .periodReportFormat: return "Звіт за %d дн."
        }
    }
}

enum GlucoseReportColors {
    static let pageBackground = Color.white
    static let primaryText = Color(red: 0.09, green: 0.12, blue: 0.16)
    static let secondaryText = Color(red: 0.35, green: 0.39, blue: 0.44)
    static let tertiaryText = Color(red: 0.55, green: 0.59, blue: 0.64)
    static let rule = Color(red: 0.84, green: 0.87, blue: 0.90)
    static let panel = Color(red: 0.96, green: 0.97, blue: 0.98)
    static let patientPanel = Color(red: 0.90, green: 0.95, blue: 1.00)
    static let clinicalBlue = Color(red: 0.05, green: 0.27, blue: 0.48)
    // Literal print colours: the app's themed status colours must not change the PDF.
    static let veryLow = Color.red
    static let low = Color.red
    static let target = Color.green
    static let high = Color.yellow
    static let veryHigh = Color.red
    static let agpOuterBand = Color(red: 0.72, green: 0.76, blue: 0.82).opacity(0.46)
    static let agpInnerBand = Color(red: 0.25, green: 0.50, blue: 0.74).opacity(0.42)
    static let agpOuterLine = Color(red: 0.50, green: 0.57, blue: 0.66)
    static let agpInnerLine = Color(red: 0.20, green: 0.41, blue: 0.62)
    static let aidBasal = GlucoseChartTreatmentStyle.basalLineColor
    static let aidScheduledBasal = aidBasal
    static let aidScheduledBasalFill = GlucoseChartTreatmentStyle.basalFillColor
    static let aidScheduledBasalFillOpacity = 0.65
    static let aidScheduledBasalLineWidth = GlucoseChartTreatmentStyle.scheduledBasalLineWidth
    static let aidScheduledBasalDash: [CGFloat] = [1.0, 1.0]
    static let aidDeliveredBasal = aidBasal
    static let aidDeliveredBasalOpacity = 0.85
    static let aidIOB = GlucoseChartTreatmentStyle.bolusColor
    static let aidIOBOpacity = 0.85
    static let aidCOB = GlucoseChartTreatmentStyle.carbsColor
    static let aidCOBOpacity = 0.85
    static let aidTreatmentMarker = Color(red: 0.22, green: 0.24, blue: 0.27).opacity(0.6)
    static let nighttimeBackground = Color.gray.opacity(0.075)
}

// MARK: - Sensor accuracy against fingersticks

/// A blood glucose check (a `BgCheck` treatment: typed in, or delivered by a meter), in mg/dL.
struct SensorAccuracyCheck: Equatable {
    let date: Date
    let mgDl: Double
}

/// A sensor reading as shown to the person, in mg/dL.
struct SensorAccuracyReading: Equatable {
    let date: Date
    let mgDl: Double
    let sensorID: String?
}

/// A calibration entered from a fingerstick. Only its time and value matter here.
struct SensorAccuracyCalibration: Equatable {
    let date: Date
    let mgDl: Double
}

/// One blood glucose check paired with the sensor reading shown about ten minutes later.
struct SensorAccuracyPair: Equatable {
    let checkDate: Date
    let readingDate: Date
    let referenceMgDl: Double
    let readingMgDl: Double
    let sensorID: String?

    /// Sensor minus meter, negative when the sensor read lower (xDrip+ `Accuracy.difference`).
    var differenceMgDl: Double { readingMgDl - referenceMgDl }

    var absoluteDifferenceMgDl: Double { abs(readingMgDl - referenceMgDl) }

    /// Absolute difference as a fraction of the meter value.
    var relativeDifference: Double { abs(readingMgDl - referenceMgDl) / referenceMgDl }

    /// "15/15" and "20/20": within `limit` mg/dL while the meter shows less than 100 mg/dL, within `limit` percent from there.
    func isWithin(limit: Double) -> Bool {
        if referenceMgDl < SensorAccuracyEngine.percentageThresholdMgDl {
            return absoluteDifferenceMgDl <= limit
        }
        return absoluteDifferenceMgDl <= referenceMgDl * limit / 100
    }
}

/// Accuracy of a set of pairs: xDrip+ `Accuracy.evaluateAccuracy` (mean absolute difference, signed mean and the bias ratio)
/// plus the usual MARD and the share of readings within 15/15 and 20/20.
struct SensorAccuracySummary: Equatable {
    enum Tendency: Equatable {
        case balanced
        case high
        case low
    }

    /// Fewest pairs for which a tendency is stated; with one or two pairs the bias ratio is always near 100 percent.
    static let minimumPairsForTendency = 3
    /// xDrip+ calls errors "skewed" when the bias is at least this percent of the mean absolute difference.
    static let skewedBiasSharePercent = 90.0

    let count: Int
    /// Mean of |sensor − meter|, mg/dL.
    let meanAbsoluteDifferenceMgDl: Double
    /// Mean of (sensor − meter), mg/dL. Negative: the sensor reads lower than the meter.
    let meanDifferenceMgDl: Double
    /// Mean absolute relative difference, percent of the meter value.
    let mardPercent: Double
    /// Percent of pairs within 15 mg/dL (meter under 100) or 15 percent (meter from 100).
    let within15Percent: Double
    let within20Percent: Double

    /// |mean difference| as a percent of the mean absolute difference (xDrip+ `signed_ratio`); 100 means every error points the same way.
    var biasSharePercent: Double? {
        guard meanAbsoluteDifferenceMgDl > 0 else { return nil }
        return abs(meanDifferenceMgDl) / meanAbsoluteDifferenceMgDl * 100
    }

    var tendency: Tendency? {
        guard count >= Self.minimumPairsForTendency, let share = biasSharePercent else { return nil }
        if share < Self.skewedBiasSharePercent { return .balanced }
        return meanDifferenceMgDl < 0 ? .low : .high
    }

    static func make(from pairs: [SensorAccuracyPair]) -> SensorAccuracySummary? {
        guard !pairs.isEmpty else { return nil }
        var absoluteTotal = 0.0
        var signedTotal = 0.0
        var relativeTotal = 0.0
        var within15 = 0
        var within20 = 0
        for pair in pairs {
            absoluteTotal += pair.absoluteDifferenceMgDl
            signedTotal += pair.differenceMgDl
            relativeTotal += pair.relativeDifference
            if pair.isWithin(limit: 15) { within15 += 1 }
            if pair.isWithin(limit: 20) { within20 += 1 }
        }
        let count = Double(pairs.count)
        return SensorAccuracySummary(
            count: pairs.count,
            meanAbsoluteDifferenceMgDl: absoluteTotal / count,
            meanDifferenceMgDl: signedTotal / count,
            mardPercent: relativeTotal / count * 100,
            within15Percent: Double(within15) / count * 100,
            within20Percent: Double(within20) / count * 100
        )
    }
}

/// Which source and algorithm produced a sensor's readings, remembered while that sensor was active:
/// a stored reading does not say which glucose model or calibration mode made it.
struct SensorAccuracyLabel: Codable, Equatable {
    var source: String
    /// `Sibionics2GlucoseModel` raw value, Sibionics sensors only.
    var glucoseModelRaw: Int?
    /// `Sibionics2CalibrationMode` raw value, Sibionics sensors only.
    var calibrationModeRaw: Int?
    /// How many days the sensor is made for. The sensor history compares it with the days it worked.
    var lifeDays: Double?
}

/// The labels of the last sensors in UserDefaults (a small JSON dictionary keyed by `Sensor.id`).
enum SensorAccuracyLabelStore {
    static let defaultsKey = "sensorAccuracyLabels"
    static let maximumEntries = 40

    private struct Stored: Codable {
        var label: SensorAccuracyLabel
        var updated: Date
    }

    private static func loadStored(_ userDefaults: UserDefaults) -> [String: Stored] {
        guard let data = userDefaults.data(forKey: defaultsKey),
              let stored = try? JSONDecoder().decode([String: Stored].self, from: data) else { return [:] }
        return stored
    }

    static func load(userDefaults: UserDefaults = .standard) -> [String: SensorAccuracyLabel] {
        loadStored(userDefaults).mapValues { $0.label }
    }

    /// Stores the label of a sensor; returns false when it was already stored unchanged (nothing is written then).
    @discardableResult
    static func record(sensorID: String, label: SensorAccuracyLabel, now: Date = Date(), userDefaults: UserDefaults = .standard) -> Bool {
        var stored = loadStored(userDefaults)
        if stored[sensorID]?.label == label { return false }
        stored[sensorID] = Stored(label: label, updated: now)
        if stored.count > maximumEntries {
            let oldestFirst = stored.keys.sorted { (stored[$0]?.updated ?? Date.distantPast) < (stored[$1]?.updated ?? Date.distantPast) }
            for key in oldestFirst.prefix(stored.count - maximumEntries) {
                stored.removeValue(forKey: key)
            }
        }
        guard let data = try? JSONEncoder().encode(stored) else { return false }
        userDefaults.set(data, forKey: defaultsKey)
        return true
    }
}

/// What Statistics knows about a sensor when it labels an accuracy group.
struct SensorAccuracySensorInfo: Equatable {
    let startDate: Date
    let label: SensorAccuracyLabel?
    /// The sensor has a calibration with a curve (not a `NoCalibrator` placeholder), so its calibration mode matters.
    let hasCalibrations: Bool
}

/// The accuracy of one sensor.
struct SensorAccuracyGroup: Equatable, Identifiable {
    let id: String
    let sensorStart: Date?
    let source: String?
    let glucoseModelRaw: Int?
    /// Set only when the sensor was calibrated.
    let calibrationModeRaw: Int?
    let summary: SensorAccuracySummary

    /// Glucose model and calibration mode in the words of the device screen, when the sensor has them.
    var algorithmTitles: [String] {
        var titles = [String]()
        if let raw = glucoseModelRaw, let model = Sibionics2GlucoseModel(rawValue: raw) { titles.append(model.title) }
        if let raw = calibrationModeRaw, let mode = Sibionics2CalibrationMode(rawValue: raw) { titles.append(mode.title) }
        return titles
    }
}

struct SensorAccuracyReport: Equatable {
    var overall: SensorAccuracySummary?
    /// Newest sensor first.
    var groups: [SensorAccuracyGroup] = []
    /// Checks that were also entered as a calibration: the sensor was adjusted to them, so they say nothing about it.
    var usedForCalibrationCount = 0
    /// Checks old enough to have a reading, with none close to ten minutes after them.
    var unpairedCount = 0

    var isEmpty: Bool { overall == nil && usedForCalibrationCount == 0 && unpairedCount == 0 }
}

/// Port of xDrip+ `Accuracy` and `BloodTest.evaluateAccuracy` (GPL-3.0, NightscoutFoundation/xDrip): every blood glucose check is
/// compared with the sensor reading shown `interstitialLag` after it, because interstitial glucose trails blood glucose.
/// xDrip+ takes the nearest reading within five minutes of that time (`BgGraphBuilder.DEXCOM_PERIOD`).
enum SensorAccuracyEngine {
    /// xDrip+ `AddCalibration.estimatedInterstitialLagSeconds`.
    static let interstitialLag: TimeInterval = 10 * 60
    static let pairingTolerance: TimeInterval = 5 * 60
    static let minimumReferenceMgDl = 40.0
    static let maximumReferenceMgDl = 500.0
    /// Below this meter value 15/15 and 20/20 are absolute limits in mg/dL, from it relative ones in percent (ISO 15197, Dexcom).
    static let percentageThresholdMgDl = 100.0
    static let calibrationWindow: TimeInterval = 10 * 60
    /// Calibrations keep the unrounded mg/dL value, a BG check the value rounded in the display unit.
    static let calibrationValueToleranceMgDl = 2.0

    struct Pairing: Equatable {
        var pairs: [SensorAccuracyPair] = []
        var usedForCalibration = 0
        var unpaired = 0
    }

    static func pair(checks: [SensorAccuracyCheck], readings: [SensorAccuracyReading], calibrations: [SensorAccuracyCalibration], now: Date = Date()) -> Pairing {
        let sortedReadings = readings.sorted { $0.date < $1.date }
        var result = Pairing()
        for check in checks {
            guard check.mgDl >= minimumReferenceMgDl, check.mgDl <= maximumReferenceMgDl else { continue }
            let enteredAsCalibration = calibrations.contains { calibration in
                abs(calibration.date.timeIntervalSince(check.date)) <= calibrationWindow
                    && abs(calibration.mgDl - check.mgDl) <= calibrationValueToleranceMgDl
            }
            if enteredAsCalibration {
                result.usedForCalibration += 1
                continue
            }
            let target = check.date.addingTimeInterval(interstitialLag)
            if let index = nearestIndex(to: target, in: sortedReadings),
               abs(sortedReadings[index].date.timeIntervalSince(target)) <= pairingTolerance {
                let reading = sortedReadings[index]
                result.pairs.append(SensorAccuracyPair(
                    checkDate: check.date,
                    readingDate: reading.date,
                    referenceMgDl: check.mgDl,
                    readingMgDl: reading.mgDl,
                    sensorID: reading.sensorID
                ))
            } else if target.addingTimeInterval(pairingTolerance) <= now {
                // A check from the last minutes has no reading yet; it is neither counted nor lost.
                result.unpaired += 1
            }
        }
        return result
    }

    /// The reading closest to `target` in a list sorted by date; the earlier one when two are equally close.
    static func nearestIndex(to target: Date, in readings: [SensorAccuracyReading]) -> Int? {
        guard !readings.isEmpty else { return nil }
        var low = 0
        var high = readings.count
        while low < high {
            let middle = (low + high) / 2
            if readings[middle].date < target {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var best: Int?
        for index in [low - 1, low] where readings.indices.contains(index) {
            if let current = best {
                let currentDistance = abs(readings[current].date.timeIntervalSince(target))
                let candidateDistance = abs(readings[index].date.timeIntervalSince(target))
                if candidateDistance < currentDistance { best = index }
            } else {
                best = index
            }
        }
        return best
    }

    static func report(pairing: Pairing, sensors: [String: SensorAccuracySensorInfo]) -> SensorAccuracyReport {
        var report = SensorAccuracyReport()
        report.usedForCalibrationCount = pairing.usedForCalibration
        report.unpairedCount = pairing.unpaired
        report.overall = SensorAccuracySummary.make(from: pairing.pairs)

        let bySensor = Dictionary(grouping: pairing.pairs) { $0.sensorID ?? "" }
        var groups = [SensorAccuracyGroup]()
        for (key, pairs) in bySensor {
            guard let summary = SensorAccuracySummary.make(from: pairs) else { continue }
            let info = key.isEmpty ? nil : sensors[key]
            let calibrated = info?.hasCalibrations ?? false
            groups.append(SensorAccuracyGroup(
                id: key,
                sensorStart: info?.startDate,
                source: info?.label?.source,
                glucoseModelRaw: info?.label?.glucoseModelRaw,
                calibrationModeRaw: calibrated ? info?.label?.calibrationModeRaw : nil,
                summary: summary
            ))
        }
        groups.sort { lhs, rhs in
            switch (lhs.sensorStart, rhs.sensorStart) {
            case let (left?, right?):
                return left != right ? left > right : lhs.id < rhs.id
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            case (nil, nil):
                return lhs.id < rhs.id
            }
        }
        report.groups = groups
        return report
    }
}

// MARK: - Advanced glucose metrics

// Port of JugglucoNG's `StatsAnalytics` (ui/stats/StatsAnalytics.kt) and the way its `StatsViewModel` wires the
// numbers together: Glycemia Risk Index, Kovatchev's LBGI/HBGI, the glucose variability index (GVI), the personal
// glycemic state (PGS, `psg` in JugglucoNG), MAGE, MODD, the dawn rise, the longest in-range streak, the
// interquartile range and the comparison with the period before. Pure maths over `GlucoseMetricPoint`s: no Core Data, no UI.
// Vectors in `AdvancedGlucoseMetricsTests` come from the unchanged Kotlin run on the JVM (`tools/advanced_metrics_reference`).
// Differences from JugglucoNG: doubles instead of floats, the five bands are the consensus limits this screen already
// uses (JugglucoNG takes the user's own bands), and a reading of exactly 250 mg/dL is high, not very high, as in the
// consensus and in `GlucoseReportRangeDistribution`.

/// One reading for the advanced metrics: whole milliseconds since 1970 and mg/dL.
struct GlucoseMetricPoint: Equatable {
    var milliseconds: Int64
    var mgDl: Double
}

/// The limits the risk index, the personal glycemic state and the in-range streak work on, in mg/dL.
struct GlucoseMetricBands: Equatable {
    var veryLow: Double
    var low: Double
    var high: Double
    var veryHigh: Double

    /// The international consensus limits (54 / 70 / 180 / 250) of the rest of the Statistics screen.
    static let consensus = GlucoseMetricBands(
        veryLow: GlucoseReportClinicalConstants.veryLowMgDl,
        low: GlucoseReportClinicalConstants.timeInRangeLowMgDl,
        high: GlucoseReportClinicalConstants.timeInRangeHighMgDl,
        veryHigh: GlucoseReportClinicalConstants.veryHighMgDl
    )
}

/// Share of readings, in percent, in each of the five bands.
struct GlucoseBandShares: Equatable {
    var veryLow = 0.0
    var low = 0.0
    var inRange = 0.0
    var high = 0.0
    var veryHigh = 0.0
}

/// Glycemia Risk Index zones, split at every 20 points (Klonoff et al., 2023).
enum GlycemiaRiskZone: Int, CaseIterable, Equatable {
    case a, b, c, d, e

    init(value: Double) {
        if value < 20 {
            self = .a
        } else if value < 40 {
            self = .b
        } else if value < 60 {
            self = .c
        } else if value < 80 {
            self = .d
        } else {
            self = .e
        }
    }

    var letter: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .c: return "C"
        case .d: return "D"
        case .e: return "E"
        }
    }
}

/// GRI = 3.0 x very low % + 2.4 x low % + 1.6 x very high % + 0.8 x high %, at most 100.
struct GlycemiaRiskIndex: Equatable {
    var value = 0.0
    var zone = GlycemiaRiskZone.a
    var hypoComponent = 0.0
    var hyperComponent = 0.0
}

/// Kovatchev's low and high blood glucose indices.
struct GlucoseRiskIndices: Equatable {
    var lbgi = 0.0
    var hbgi = 0.0
}

enum GlucoseVariabilityLevel: Equatable {
    case veryStable, stable, moderate, unstable
}

struct GlucoseVariabilityIndex: Equatable {
    var value = 1.0
    var level = GlucoseVariabilityLevel.veryStable
    /// 100 at GVI 0.8, 0 from GVI 2.4.
    var stabilityPercent = 100.0
    var rateOfChangeMgDlPerMinute = 0.0
}

enum PersonalGlycemicStateKind: Equatable {
    case stable, elevated, low, unstable
}

/// JugglucoNG's personal glycemic state: the average, how sure it is and how the first half of the period compares with the second.
struct PersonalGlycemicState: Equatable {
    var baselineMgDl = 0.0
    var state = PersonalGlycemicStateKind.stable
    /// (first half average - second half average) / second half average, between -1 and 1: positive when glucose was higher earlier.
    var trend = 0.0
    var confidencePercent = 0.0
}

/// One calendar day of readings, for the in-range streak.
struct GlucoseDayRange: Equatable {
    let start: Date
    let readingCount: Int
    let inRangePercent: Double
}

/// The numbers that are carried across two periods.
struct GlucosePeriodScalars: Equatable {
    var readingCount = 0
    var averageMgDl = 0.0
    var inRangePercent = 0.0
    var cvPercent = 0.0
    var griValue = 0.0
    var lowPercent = 0.0
    var highPercent = 0.0
}

struct GlucosePeriodComparison: Equatable {
    let current: GlucosePeriodScalars
    let inRangeDelta: Double
    let averageDelta: Double
    let cvDelta: Double
    let griDelta: Double
    let previous: GlucosePeriodScalars
}

/// Everything the advanced metrics cards read for one period.
struct GlucoseAdvancedMetrics: Equatable {
    var readingCount = 0
    var medianMgDl = 0.0
    var firstQuartileMgDl = 0.0
    var thirdQuartileMgDl = 0.0
    var gri = GlycemiaRiskIndex()
    var risk = GlucoseRiskIndices()
    var gvi = GlucoseVariabilityIndex()
    var psg = PersonalGlycemicState()
    var mageMgDl = 0.0
    var moddMgDl = 0.0
    var dawnRiseMgDl = 0.0
    var bestStreakDays = 0
    var comparison: GlucosePeriodComparison?

    var interquartileRangeMgDl: Double {
        max(thirdQuartileMgDl - firstQuartileMgDl, 0)
    }
}

enum GlucoseAdvancedAnalytics {
    static let minuteMilliseconds: Int64 = 60_000
    static let dayMilliseconds: Int64 = 86_400_000
    /// The longest period that is compared with the one before it (7, 30, 60 and 90 days).
    static let maximumComparisonDays = 90
    /// Below this a change from one period to the next is noise.
    static let minimumComparisonReadings = 24
    /// The earlier period needs this share of the current period's readings to count.
    static let minimumComparisonCoverage = 0.6

    private static let defaultCadenceMilliseconds: Int64 = 5 * minuteMilliseconds
    private static let variabilityBucketMilliseconds: Int64 = 5 * minuteMilliseconds
    private static let noiseSpikeThresholdMgDl = 18.0
    private static let noiseNeighbourDistanceMgDl = 9.0
    private static let maximumRateMgDlPerMinute = 6.0
    private static let maximumPsgConfidenceSamples = 288.0

    // MARK: Input

    /// Readings as points, oldest first.
    static func points(from samples: [(date: Date, mgDl: Double)]) -> [GlucoseMetricPoint] {
        sortedByTime(samples.map {
            GlucoseMetricPoint(milliseconds: Int64(($0.date.timeIntervalSince1970 * 1000).rounded()), mgDl: $0.mgDl)
        })
    }

    static func sortedByTime(_ points: [GlucoseMetricPoint]) -> [GlucoseMetricPoint] {
        var previous = Int64.min
        for point in points {
            if point.milliseconds < previous {
                return points.sorted { $0.milliseconds < $1.milliseconds }
            }
            previous = point.milliseconds
        }
        return points
    }

    /// Median gap between readings, between one and fifteen minutes; five minutes when there are too few.
    static func cadenceMilliseconds(_ points: [GlucoseMetricPoint]) -> Int64 {
        guard points.count >= 3 else { return defaultCadenceMilliseconds }
        var deltas = [Int64]()
        deltas.reserveCapacity(points.count - 1)
        for index in 1 ..< points.count {
            let delta = points[index].milliseconds - points[index - 1].milliseconds
            if delta >= minuteMilliseconds && delta <= 15 * minuteMilliseconds {
                deltas.append(delta)
            }
        }
        guard !deltas.isEmpty else { return defaultCadenceMilliseconds }
        deltas.sort()
        return deltas[deltas.count / 2]
    }

    /// Linear-interpolated percentile (0...1) over an already sorted list.
    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        guard sorted.count > 1 else { return sorted[0] }
        let position = min(max(fraction, 0), 1) * Double(sorted.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, sorted.count - 1)
        let weight = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * weight
    }

    // MARK: Bands, GRI, LBGI/HBGI

    static func bandShares(_ values: [Double], bands: GlucoseMetricBands = .consensus) -> GlucoseBandShares {
        guard !values.isEmpty else { return GlucoseBandShares() }
        var veryLow = 0, low = 0, inRange = 0, high = 0, veryHigh = 0
        for value in values {
            if value < bands.veryLow {
                veryLow += 1
            } else if value < bands.low {
                low += 1
            } else if value <= bands.high {
                inRange += 1
            } else if value <= bands.veryHigh {
                high += 1
            } else {
                veryHigh += 1
            }
        }
        let total = Double(values.count)
        return GlucoseBandShares(
            veryLow: Double(veryLow) * 100 / total,
            low: Double(low) * 100 / total,
            inRange: Double(inRange) * 100 / total,
            high: Double(high) * 100 / total,
            veryHigh: Double(veryHigh) * 100 / total
        )
    }

    static func glycemiaRiskIndex(_ values: [Double], bands: GlucoseMetricBands = .consensus) -> GlycemiaRiskIndex {
        guard !values.isEmpty else { return GlycemiaRiskIndex() }
        let shares = bandShares(values, bands: bands)
        let hypo = 3.0 * shares.veryLow + 2.4 * shares.low
        let hyper = 1.6 * shares.veryHigh + 0.8 * shares.high
        let value = min(max(hypo + hyper, 0), 100)
        return GlycemiaRiskIndex(value: value, zone: GlycemiaRiskZone(value: value), hypoComponent: hypo, hyperComponent: hyper)
    }

    /// Risk of each reading is 10 f(x)^2 with f(x) = 1.509 (ln(x)^1.084 - 5.381); LBGI averages it over the readings below the
    /// symmetry point (about 112.6 mg/dL), HBGI over the readings above, both divided by all readings.
    static func riskIndices(_ values: [Double]) -> GlucoseRiskIndices {
        var lowSum = 0.0
        var highSum = 0.0
        var counted = 0
        for value in values where value > 0 {
            let transformed = 1.509 * (pow(log(value), 1.084) - 5.381)
            let risk = 10 * transformed * transformed
            if transformed < 0 {
                lowSum += risk
            } else {
                highSum += risk
            }
            counted += 1
        }
        guard counted > 0 else { return GlucoseRiskIndices() }
        return GlucoseRiskIndices(lbgi: lowSum / Double(counted), hbgi: highSum / Double(counted))
    }

    // MARK: Noise-robust series, GVI, PGS

    /// The series the variability scores work on: the median of every five-minute bucket (so a 1-minute sensor counts like a
    /// 5-minute one), lone spikes replaced by the mean of their neighbours and jumps limited to 6 mg/dL per minute.
    static func variabilitySeries(_ input: [GlucoseMetricPoint]) -> [GlucoseMetricPoint] {
        let points = sortedByTime(input)
        if points.count <= 8 { return points }

        var series = [GlucoseMetricPoint]()
        var start = 0
        while start < points.count {
            let bucket = points[start].milliseconds / variabilityBucketMilliseconds
            var end = start + 1
            while end < points.count && points[end].milliseconds / variabilityBucketMilliseconds == bucket {
                end += 1
            }
            let center = points[start + (end - start) / 2]
            let median = percentile(points[start ..< end].map { $0.mgDl }.sorted(), 0.5)
            series.append(GlucoseMetricPoint(milliseconds: center.milliseconds, mgDl: median))
            start = end
        }
        if series.count <= 2 { return series }

        for index in 1 ..< series.count - 1 {
            let previous = series[index - 1].mgDl
            let current = series[index].mgDl
            let next = series[index + 1].mgDl
            let neighbourhoodMiddle = (previous + next) / 2
            if abs(current - neighbourhoodMiddle) >= noiseSpikeThresholdMgDl && abs(previous - next) <= noiseNeighbourDistanceMgDl {
                series[index].mgDl = neighbourhoodMiddle
            }
        }

        for index in 1 ..< series.count {
            let previous = series[index - 1]
            let current = series[index]
            let elapsedMinutes = max(Double(current.milliseconds - previous.milliseconds) / 60_000, 1)
            let maximumDelta = maximumRateMgDlPerMinute * elapsedMinutes
            let delta = current.mgDl - previous.mgDl
            if abs(delta) > maximumDelta {
                series[index].mgDl = previous.mgDl + (delta < 0 ? -maximumDelta : maximumDelta)
            }
        }
        return series
    }

    static func variabilityIndex(_ input: [GlucoseMetricPoint], averageMgDl: Double, standardDeviationMgDl: Double) -> GlucoseVariabilityIndex {
        guard input.count >= 2 else { return GlucoseVariabilityIndex() }
        let points = sortedByTime(input)
        var totalDelta = 0.0
        var rateSum = 0.0
        var rateSamples = 0
        for index in 1 ..< points.count {
            let delta = abs(points[index].mgDl - points[index - 1].mgDl)
            let elapsedMinutes = Double(points[index].milliseconds - points[index - 1].milliseconds) / 60_000
            totalDelta += delta
            if elapsedMinutes > 0 && elapsedMinutes < 30 {
                rateSum += delta / elapsedMinutes
                rateSamples += 1
            }
        }
        let meanDelta = totalDelta / Double(max(points.count - 1, 1))
        let cvFactor = averageMgDl > 0 ? max(standardDeviationMgDl / averageMgDl, 0) : 0
        let rateOfChange = rateSamples > 0 ? rateSum / Double(rateSamples) : 0
        let normalizedDelta = averageMgDl > 0 ? min(max(meanDelta / averageMgDl, 0), 1.2) : 0
        let normalizedRate = min(max(rateOfChange / 3.5, 0), 1)
        let value = min(max(1 + cvFactor * 1.1 + normalizedDelta * 0.9 + normalizedRate * 0.6, 0.8), 3)
        let stability = min(max((2.4 - value) / 1.6 * 100, 0), 100)
        let level: GlucoseVariabilityLevel
        if value < 1.25 {
            level = .veryStable
        } else if value < 1.55 {
            level = .stable
        } else if value < 1.90 {
            level = .moderate
        } else {
            level = .unstable
        }
        return GlucoseVariabilityIndex(value: value, level: level, stabilityPercent: stability, rateOfChangeMgDlPerMinute: rateOfChange)
    }

    static func personalGlycemicState(
        _ input: [GlucoseMetricPoint],
        averageMgDl: Double,
        cvPercent: Double,
        bands: GlucoseMetricBands = .consensus
    ) -> PersonalGlycemicState {
        guard !input.isEmpty else { return PersonalGlycemicState() }
        let points = sortedByTime(input)
        let half = points.count / 2
        let firstHalfAverage = half > 0 ? mean(points[..<half].map { $0.mgDl }) : averageMgDl
        let secondHalfAverage = half < points.count ? mean(points[half...].map { $0.mgDl }) : averageMgDl
        let trend = secondHalfAverage > 0 ? min(max((firstHalfAverage - secondHalfAverage) / secondHalfAverage, -1), 1) : 0
        let sampleShare = min(Double(points.count), maximumPsgConfidenceSamples) / maximumPsgConfidenceSamples
        let confidence = min(max(sampleShare * min(max(100 - cvPercent, 0), 100), 0), 100)
        let state: PersonalGlycemicStateKind
        if averageMgDl < bands.low {
            state = .low
        } else if averageMgDl > bands.high {
            state = .elevated
        } else if cvPercent > 36 {
            state = .unstable
        } else {
            state = .stable
        }
        return PersonalGlycemicState(baselineMgDl: averageMgDl, state: state, trend: trend, confidencePercent: confidence)
    }

    // MARK: MAGE, MODD, dawn rise, streak

    /// Mean amplitude of the swings (peak to nadir and back) that are larger than one standard deviation, on the noise-robust series.
    static func mage(_ points: [GlucoseMetricPoint]) -> Double {
        let values = variabilitySeries(points).map { $0.mgDl }
        guard values.count >= 5 else { return 0 }
        let average = mean(values)
        let variance = values.reduce(0.0) { $0 + ($1 - average) * ($1 - average) } / Double(values.count)
        let deviation = variance.squareRoot()
        guard deviation > 0 else { return 0 }

        var extrema = [values[0]]
        for index in 1 ..< values.count - 1 {
            let previous = values[index - 1]
            let current = values[index]
            let next = values[index + 1]
            let isPeak = current > previous && current >= next
            let isNadir = current < previous && current <= next
            if isPeak || isNadir {
                extrema.append(current)
            }
        }
        extrema.append(values[values.count - 1])

        var total = 0.0
        var counted = 0
        for index in 1 ..< extrema.count {
            let amplitude = abs(extrema[index] - extrema[index - 1])
            if amplitude > deviation {
                total += amplitude
                counted += 1
            }
        }
        return counted == 0 ? 0 : total / Double(counted)
    }

    /// Mean of daily differences: every reading against the reading nearest to the same time a day earlier (at most half a cadence away).
    static func modd(_ points: [GlucoseMetricPoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        let tolerance = max(cadenceMilliseconds(points) / 2, 30_000)
        let last = points.count - 1
        var sum = 0.0
        var counted = 0
        var candidateIndex = 0
        for point in points {
            let target = point.milliseconds - dayMilliseconds
            while candidateIndex < last && points[candidateIndex + 1].milliseconds <= target {
                candidateIndex += 1
            }
            // The loop stops at the last reading at or before the target; the first one after it can be the nearer of the two.
            var candidate = points[candidateIndex]
            if candidateIndex < last {
                let next = points[candidateIndex + 1]
                if abs(next.milliseconds - target) < abs(candidate.milliseconds - target) {
                    candidate = next
                }
            }
            if abs(candidate.milliseconds - target) <= tolerance {
                sum += abs(point.mgDl - candidate.mgDl)
                counted += 1
            }
        }
        return counted == 0 ? 0 : sum / Double(counted)
    }

    /// Readings of one local calendar day: where they start and end in the point list.
    struct LocalDay {
        let start: Date
        let range: Range<Int>
    }

    /// Splits the readings by local calendar day and returns the local hour of each reading.
    static func localDays(_ points: [GlucoseMetricPoint], calendar: Calendar) -> (days: [LocalDay], hours: [Int]) {
        var days = [LocalDay]()
        var hours = [Int]()
        hours.reserveCapacity(points.count)
        var currentKey = 0
        var currentStart = Date(timeIntervalSince1970: 0)
        var begin = 0
        for (index, point) in points.enumerated() {
            let date = Date(timeIntervalSince1970: Double(point.milliseconds) / 1000)
            let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            let key = (components.year ?? 0) * 10_000 + (components.month ?? 0) * 100 + (components.day ?? 0)
            hours.append(components.hour ?? 0)
            if index == 0 {
                currentKey = key
                currentStart = calendar.startOfDay(for: date)
            } else if key != currentKey {
                days.append(LocalDay(start: currentStart, range: begin ..< index))
                currentKey = key
                currentStart = calendar.startOfDay(for: date)
                begin = index
            }
        }
        if !points.isEmpty {
            days.append(LocalDay(start: currentStart, range: begin ..< points.count))
        }
        return (days, hours)
    }

    /// The dawn phenomenon: the median over the days of the climb from the lowest reading between 00:00 and 05:59 to the highest one
    /// after it between 04:00 and 09:59.
    static func dawnRise(_ points: [GlucoseMetricPoint], days: [LocalDay], hours: [Int]) -> Double {
        var rises = [Double]()
        for day in days {
            var nadirIndex: Int?
            for index in day.range where hours[index] <= 5 {
                if let current = nadirIndex {
                    if points[index].mgDl < points[current].mgDl { nadirIndex = index }
                } else {
                    nadirIndex = index
                }
            }
            guard let nadir = nadirIndex else { continue }
            var peakIndex: Int?
            for index in day.range where hours[index] >= 4 && hours[index] <= 9 && points[index].milliseconds > points[nadir].milliseconds {
                if let current = peakIndex {
                    if points[index].mgDl > points[current].mgDl { peakIndex = index }
                } else {
                    peakIndex = index
                }
            }
            guard let peak = peakIndex else { continue }
            let rise = points[peak].mgDl - points[nadir].mgDl
            if rise > 0 {
                rises.append(rise)
            }
        }
        guard !rises.isEmpty else { return 0 }
        rises.sort()
        return rises[rises.count / 2]
    }

    static func dayRanges(_ points: [GlucoseMetricPoint], days: [LocalDay], bands: GlucoseMetricBands = .consensus) -> [GlucoseDayRange] {
        days.map { day in
            var inRange = 0
            for index in day.range where points[index].mgDl >= bands.low && points[index].mgDl <= bands.high {
                inRange += 1
            }
            return GlucoseDayRange(start: day.start, readingCount: day.range.count, inRangePercent: Double(inRange) * 100 / Double(day.range.count))
        }
    }

    /// Longest run of consecutive calendar days with at least `thresholdPercent` of the readings in range.
    static func bestInRangeStreak(_ days: [GlucoseDayRange], thresholdPercent: Double = 70, calendar: Calendar) -> Int {
        var best = 0
        var current = 0
        var previousStart: Date?
        for day in days {
            var consecutive = false
            if let previousStart, let next = calendar.date(byAdding: .day, value: 1, to: previousStart) {
                consecutive = calendar.isDate(next, inSameDayAs: day.start)
            }
            if day.inRangePercent >= thresholdPercent {
                current = consecutive ? current + 1 : 1
            } else {
                current = 0
            }
            best = max(best, current)
            previousStart = day.start
        }
        return best
    }

    // MARK: Comparison with the period before

    static func periodScalars(_ values: [Double], bands: GlucoseMetricBands = .consensus) -> GlucosePeriodScalars {
        guard !values.isEmpty else { return GlucosePeriodScalars() }
        let average = mean(values)
        let variance = values.reduce(0.0) { $0 + ($1 - average) * ($1 - average) } / Double(values.count)
        let deviation = variance.squareRoot()
        let shares = bandShares(values, bands: bands)
        return GlucosePeriodScalars(
            readingCount: values.count,
            averageMgDl: average,
            inRangePercent: shares.inRange,
            cvPercent: average > 0 ? deviation / average * 100 : 0,
            griValue: glycemiaRiskIndex(values, bands: bands).value,
            lowPercent: shares.veryLow + shares.low,
            highPercent: shares.high + shares.veryHigh
        )
    }

    static func compare(current: GlucosePeriodScalars, previous: GlucosePeriodScalars) -> GlucosePeriodComparison? {
        guard current.readingCount > 0, previous.readingCount > 0 else { return nil }
        return GlucosePeriodComparison(
            current: current,
            inRangeDelta: current.inRangePercent - previous.inRangePercent,
            averageDelta: current.averageMgDl - previous.averageMgDl,
            cvDelta: current.cvPercent - previous.cvPercent,
            griDelta: current.griValue - previous.griValue,
            previous: previous
        )
    }

    /// The comparison, or nil when either period has too few readings to say anything honest.
    static func comparison(currentValues: [Double], previousValues: [Double], bands: GlucoseMetricBands = .consensus) -> GlucosePeriodComparison? {
        guard currentValues.count >= minimumComparisonReadings,
              Double(previousValues.count) >= Double(currentValues.count) * minimumComparisonCoverage else { return nil }
        return compare(current: periodScalars(currentValues, bands: bands), previous: periodScalars(previousValues, bands: bands))
    }

    // MARK: Everything for one period

    /// - Parameters:
    ///   - points: the readings of the period.
    ///   - previousValues: mg/dL values of the equally long period before it, when there is one to compare with.
    static func metrics(
        points input: [GlucoseMetricPoint],
        previousValues: [Double]? = nil,
        bands: GlucoseMetricBands = .consensus,
        calendar: Calendar = .current
    ) -> GlucoseAdvancedMetrics {
        let points = sortedByTime(input)
        guard !points.isEmpty else { return GlucoseAdvancedMetrics() }

        let values = points.map { $0.mgDl }
        let sortedValues = values.sorted()
        let count = sortedValues.count
        let average = mean(values)
        let median = count % 2 == 0 ? (sortedValues[count / 2 - 1] + sortedValues[count / 2]) / 2 : sortedValues[count / 2]

        // The variability scores use the noise-robust series, the personal glycemic state the plain average.
        let series = variabilitySeries(points)
        let seriesValues = series.map { $0.mgDl }
        let seriesAverage = mean(seriesValues)
        let seriesVariance = seriesValues.reduce(0.0) { $0 + ($1 - seriesAverage) * ($1 - seriesAverage) } / Double(seriesValues.count)
        let seriesDeviation = seriesVariance.squareRoot()
        let seriesCv = seriesAverage > 0 ? seriesDeviation / seriesAverage * 100 : 0

        let local = localDays(points, calendar: calendar)
        let ranges = dayRanges(points, days: local.days, bands: bands)

        return GlucoseAdvancedMetrics(
            readingCount: count,
            medianMgDl: median,
            firstQuartileMgDl: percentile(sortedValues, 0.25),
            thirdQuartileMgDl: percentile(sortedValues, 0.75),
            gri: glycemiaRiskIndex(values, bands: bands),
            risk: riskIndices(values),
            gvi: variabilityIndex(series, averageMgDl: seriesAverage, standardDeviationMgDl: seriesDeviation),
            psg: personalGlycemicState(series, averageMgDl: average, cvPercent: seriesCv, bands: bands),
            mageMgDl: mage(points),
            moddMgDl: modd(points),
            dawnRiseMgDl: dawnRise(points, days: local.days, hours: local.hours),
            bestStreakDays: bestInRangeStreak(ranges, calendar: calendar),
            comparison: previousValues.flatMap { comparison(currentValues: values, previousValues: $0, bands: bands) }
        )
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Detailed report

/// The optional parts of the PDF report; the summary page with the AGP is always included.
struct GlucoseReportSections: OptionSet, Hashable {
    let rawValue: Int

    static let lastSevenDays = GlucoseReportSections(rawValue: 1 << 0)
    static let dailySummary = GlucoseReportSections(rawValue: 1 << 1)
    static let patterns = GlucoseReportSections(rawValue: 1 << 2)
    static let everyDay = GlucoseReportSections(rawValue: 1 << 3)
    static let dataTables = GlucoseReportSections(rawValue: 1 << 4)
    static let insulinDelivery = GlucoseReportSections(rawValue: 1 << 5)

    /// The long sections (every day, data tables) are off until asked for.
    static let standard: GlucoseReportSections = [.lastSevenDays, .dailySummary, .patterns, .insulinDelivery]
}

/// One page of the PDF report.
enum GlucoseReportPage: Equatable {
    case summary
    case lastSevenDays
    case dailySummary
    case patterns
    /// Indices into `GlucoseReportDetail.dayCharts`.
    case dayCharts(Range<Int>)
    case hourlyTables
    /// Indices into the days of the daily log.
    case dayLog(Range<Int>)
    case insulinDelivery
    /// The only page of `GlucoseReportKind.personal`.
    case personal

    /// Calendar weeks of day charts on a page.
    static let chartWeeksPerPage = 6

    /// Every page is laid out on A4 and scaled to US Letter, so both papers hold the same.
    static func chartsPerPage(_ paperSize: GlucoseReportPaperSize) -> Int {
        chartWeeksPerPage * 7
    }

    static func logRowsPerPage(_ paperSize: GlucoseReportPaperSize) -> Int {
        35
    }

    /// The pages in printing order. Without readings only the summary and the pages of the standard report remain.
    /// - Parameter chartWeeks: `GlucoseReportDetail.chartWeeks`; nil counts whole weeks from `chartDayCount`.
    static func plan(sections: GlucoseReportSections, paperSize: GlucoseReportPaperSize, hasReadings: Bool,
                     chartDayCount: Int, logDayCount: Int, hasInsulinDelivery: Bool,
                     kind: GlucoseReportKind = .doctor, chartWeeks: [Range<Int>]? = nil) -> [GlucoseReportPage] {
        if kind == .personal { return [.personal] }
        var pages: [GlucoseReportPage] = [.summary]
        if sections.contains(.lastSevenDays) { pages.append(.lastSevenDays) }
        if sections.contains(.dailySummary) { pages.append(.dailySummary) }
        if sections.contains(.patterns), hasReadings { pages.append(.patterns) }
        if sections.contains(.everyDay) {
            let weeks = chartWeeks ?? chunks(chartDayCount, size: 7)
            pages += chunks(weeks.count, size: chartWeeksPerPage).map { page in
                .dayCharts(weeks[page.lowerBound].lowerBound ..< weeks[page.upperBound - 1].upperBound)
            }
        }
        if sections.contains(.dataTables), hasReadings {
            pages.append(.hourlyTables)
            pages += chunks(logDayCount, size: logRowsPerPage(paperSize)).map { .dayLog($0) }
        }
        if sections.contains(.insulinDelivery), hasInsulinDelivery { pages.append(.insulinDelivery) }
        return pages
    }

    private static func chunks(_ count: Int, size: Int) -> [Range<Int>] {
        stride(from: 0, to: count, by: size).map { $0 ..< min($0 + size, count) }
    }
}

/// One day of the "every day" pages.
struct GlucoseReportDayChart: Identifiable, Equatable {
    struct Point: Equatable {
        let minuteOfDay: Int
        let mgDl: Double
    }

    /// Midnight of the day.
    let date: Date
    /// The trace; a gap in the readings starts a new run.
    let segments: [[Point]]
    let averageMgDl: Double
    let lowPercentage: Double
    let targetPercentage: Double
    let highPercentage: Double

    var id: Date { date }
}

/// Readings of one hour of the day over the period.
struct GlucoseReportHourStatistics: Equatable, Identifiable {
    let hour: Int
    let count: Int
    let medianMgDl: Double
    let p10MgDl: Double
    let p25MgDl: Double
    let p75MgDl: Double
    let p90MgDl: Double
    let inRangePercentage: Double
    var averageMgDl = 0.0
    var p5MgDl = 0.0
    var p95MgDl = 0.0

    var id: Int { hour }
}

/// What one hour of one day was mostly like, for the grid of the personal page.
enum GlucoseReportHourState: Equatable {
    case noData, veryLow, low, inRange, high, veryHigh
}

/// How many days went past the limits in one hour of the day.
struct GlucoseReportHourDays: Equatable {
    /// Days that fell below 54 mg/dL in the hour, and days that stayed above it but fell below 70.
    var veryLow = 0
    var low = 0
    /// Days that rose above 250 mg/dL in the hour, and days that stayed below it but rose above 180.
    var high = 0
    var veryHigh = 0
}

/// Carbohydrates logged within half an hour.
struct GlucoseReportMeal: Equatable {
    let date: Date
    var grams: Double
}

/// Time beyond one consensus limit, counted as episodes (Glucy `computeThresholdExposures`).
struct GlucoseReportThresholdExposure: Equatable, Identifiable {
    let limitMgDl: Double
    let isLow: Bool
    let episodes: Int
    let perDay: Double
    let hoursPerDay: Double
    let averageMinutes: Int

    var id: Double { limitMgDl }
}

/// Figures only the longer report sections need, so they are not computed for the Statistics screen.
struct GlucoseReportDetail: Equatable {
    static let maximumChartDays = 90
    /// A trace breaks after this long without readings, or after three reading intervals when longer.
    static let minimumTraceGap: TimeInterval = 25 * 60
    static let maximumGridDays = 31
    /// An hour is called low from this long below the limit, and anything at all from this long with readings.
    static let minimumHourStateTime: TimeInterval = 15 * 60

    /// The latest `maximumChartDays` days that have readings, oldest first.
    var dayCharts: [GlucoseReportDayChart] = []
    var daysWithReadings = 0
    var hours: [GlucoseReportHourStatistics] = []
    var thresholds: [GlucoseReportThresholdExposure] = []
    /// Indices into `dayCharts`, one range for each calendar week that has readings.
    var chartWeeks: [Range<Int>] = []
    /// 24 entries, hour 0 first.
    var hourDays: [GlucoseReportHourDays] = []
    /// 24 states for each of the latest `maximumGridDays` days with readings, by midnight of the day.
    var hourStates: [Date: [GlucoseReportHourState]] = [:]
    /// Meals of the last seven days of the report, oldest first.
    var meals: [GlucoseReportMeal] = []

    /// - Parameters:
    ///   - samples: readings of the window, ascending.
    ///   - firstDay: midnight of the first day of the report's daily figures, `lastDay` of the last.
    ///   - carbs: logged carbohydrates of the window, any order.
    static func make(samples: [(date: Date, mgDl: Double)], firstDay: Date, lastDay: Date, averagingDays: Double,
                     carbs: [(date: Date, grams: Double)] = [], calendar: Calendar = .current) -> GlucoseReportDetail {
        guard !samples.isEmpty else { return GlucoseReportDetail() }
        let cadence = GlucoseReportEpisodes.cadence(samples.map(\.date))
        let days = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.date) }
        let dayStarts = days.keys.filter { $0 >= firstDay && $0 <= lastDay }.sorted()
        let chartDays = Array(dayStarts.suffix(maximumChartDays))
        var hourStates: [Date: [GlucoseReportHourState]] = [:]
        for day in dayStarts.suffix(maximumGridDays) {
            hourStates[day] = Self.hourStates(samples: days[day] ?? [], cadence: cadence, calendar: calendar)
        }
        let firstMealDay = calendar.date(byAdding: .day, value: -6, to: lastDay) ?? lastDay
        return GlucoseReportDetail(
            dayCharts: chartDays.map { day in
                dayChart(date: day, samples: days[day] ?? [], cadence: cadence, calendar: calendar)
            },
            daysWithReadings: dayStarts.count,
            hours: hourStatistics(samples: samples, calendar: calendar),
            thresholds: thresholdExposures(samples: samples, days: averagingDays, cadence: cadence),
            chartWeeks: weekRanges(of: chartDays, calendar: calendar),
            hourDays: hourDays(dayStarts.map { days[$0] ?? [] }, calendar: calendar),
            hourStates: hourStates,
            meals: meals(carbs.filter { $0.date >= max(firstDay, firstMealDay) }))
    }

    /// Midnight of the first day of the calendar week of `day`.
    static func weekStart(of day: Date, calendar: Calendar) -> Date {
        let offset = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -offset, to: day) ?? day
    }

    /// Runs of ascending days that share a calendar week.
    static func weekRanges(of days: [Date], calendar: Calendar) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var current: Date?
        for (index, day) in days.enumerated() {
            let week = weekStart(of: day, calendar: calendar)
            if week == current, let last = ranges.last {
                ranges[ranges.count - 1] = last.lowerBound ..< index + 1
            } else {
                ranges.append(index ..< index + 1)
                current = week
            }
        }
        return ranges
    }

    /// Entries at most half an hour after a meal's first one belong to it.
    static func meals(_ carbs: [(date: Date, grams: Double)]) -> [GlucoseReportMeal] {
        var meals: [GlucoseReportMeal] = []
        for entry in carbs.filter({ $0.grams.isFinite && $0.grams > 0 }).sorted(by: { $0.date < $1.date }) {
            if let last = meals.last, entry.date.timeIntervalSince(last.date) <= GlucoseReportInsights.mealCluster {
                meals[meals.count - 1].grams += entry.grams
            } else {
                meals.append(GlucoseReportMeal(date: entry.date, grams: entry.grams))
            }
        }
        return meals
    }

    /// - Parameter days: the readings of each day.
    static func hourDays(_ days: [[(date: Date, mgDl: Double)]], calendar: Calendar) -> [GlucoseReportHourDays] {
        var result = [GlucoseReportHourDays](repeating: GlucoseReportHourDays(), count: 24)
        for samples in days {
            var hours = [GlucoseReportHourRanges](repeating: GlucoseReportHourRanges(), count: 24)
            for sample in samples {
                hours[calendar.component(.hour, from: sample.date)].add(mgDl: sample.mgDl)
            }
            for (hour, ranges) in hours.enumerated() {
                if ranges.veryLow > 0 { result[hour].veryLow += 1 } else if ranges.low > 0 { result[hour].low += 1 }
                if ranges.veryHigh > 0 { result[hour].veryHigh += 1 } else if ranges.high > 0 { result[hour].high += 1 }
            }
        }
        return result
    }

    /// Low from 15 minutes of it, high from half of the readings; the very low or very high name needs the same of its own.
    static func hourStates(samples: [(date: Date, mgDl: Double)], cadence: TimeInterval, calendar: Calendar) -> [GlucoseReportHourState] {
        var hours = [GlucoseReportHourRanges](repeating: GlucoseReportHourRanges(), count: 24)
        for sample in samples {
            hours[calendar.component(.hour, from: sample.date)].add(mgDl: sample.mgDl)
        }
        // Readings in a quarter of an hour; whole, so that jitter around five minutes does not make it four.
        let enough = max(1, Int((minimumHourStateTime / cadence).rounded()))
        return hours.map { ranges in
            if ranges.total < enough { return .noData }
            if ranges.veryLow >= enough { return .veryLow }
            if ranges.veryLow + ranges.low >= enough { return .low }
            if ranges.veryHigh * 2 >= ranges.total { return .veryHigh }
            if (ranges.high + ranges.veryHigh) * 2 >= ranges.total { return .high }
            return .inRange
        }
    }

    /// At most two points for every five minutes, the lowest and the highest, so the trace of a sensor that reads
    /// every minute keeps its extremes without thousands of points a page.
    static func thinned(_ points: [GlucoseReportDayChart.Point]) -> [GlucoseReportDayChart.Point] {
        var result: [GlucoseReportDayChart.Point] = []
        var index = 0
        while index < points.count {
            let slot = points[index].minuteOfDay / 5
            var lowest = index, highest = index
            while index < points.count, points[index].minuteOfDay / 5 == slot {
                if points[index].mgDl < points[lowest].mgDl { lowest = index }
                if points[index].mgDl > points[highest].mgDl { highest = index }
                index += 1
            }
            result.append(points[min(lowest, highest)])
            if lowest != highest { result.append(points[max(lowest, highest)]) }
        }
        return result
    }

    static func dayChart(date: Date, samples: [(date: Date, mgDl: Double)], cadence: TimeInterval,
                         calendar: Calendar) -> GlucoseReportDayChart {
        let gap = max(minimumTraceGap, 3 * cadence)
        var segments: [[GlucoseReportDayChart.Point]] = []
        var previous: Date?
        for sample in samples {
            let time = calendar.dateComponents([.hour, .minute], from: sample.date)
            let point = GlucoseReportDayChart.Point(minuteOfDay: (time.hour ?? 0) * 60 + (time.minute ?? 0), mgDl: sample.mgDl)
            // When the clock goes back, the repeated hour is drawn as a line of its own.
            if let previous, sample.date.timeIntervalSince(previous) <= gap,
               let last = segments.last?.last, last.minuteOfDay <= point.minuteOfDay {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
            previous = sample.date
        }

        let count = Double(max(samples.count, 1))
        let low = samples.filter { $0.mgDl < GlucoseReportClinicalConstants.timeInRangeLowMgDl }.count
        let high = samples.filter { $0.mgDl > GlucoseReportClinicalConstants.timeInRangeHighMgDl }.count
        return GlucoseReportDayChart(
            date: date,
            segments: cadence < 150 ? segments.map(thinned) : segments,
            averageMgDl: samples.reduce(0) { $0 + $1.mgDl } / count,
            lowPercentage: Double(low) / count * 100,
            targetPercentage: Double(samples.count - low - high) / count * 100,
            highPercentage: Double(high) / count * 100)
    }

    /// 24 entries, one for each hour of the day in local time.
    static func hourStatistics(samples: [(date: Date, mgDl: Double)], calendar: Calendar = .current) -> [GlucoseReportHourStatistics] {
        var values = [[Double]](repeating: [], count: 24)
        for sample in samples {
            values[calendar.component(.hour, from: sample.date)].append(sample.mgDl)
        }
        return values.indices.map { hour in
            let sorted = values[hour].sorted()
            let inRange = sorted.filter {
                $0 >= GlucoseReportClinicalConstants.timeInRangeLowMgDl && $0 <= GlucoseReportClinicalConstants.timeInRangeHighMgDl
            }.count
            return GlucoseReportHourStatistics(
                hour: hour,
                count: sorted.count,
                medianMgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.5),
                p10MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.1),
                p25MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.25),
                p75MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.75),
                p90MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.9),
                inRangePercentage: sorted.isEmpty ? 0 : Double(inRange) / Double(sorted.count) * 100,
                averageMgDl: sorted.isEmpty ? 0 : sorted.reduce(0, +) / Double(sorted.count),
                p5MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.05),
                p95MgDl: GlucoseAdvancedAnalytics.percentile(sorted, 0.95))
        }
    }

    /// Episodes past 54, 70, 180 and 250 mg/dL; the hours per day are those of the episodes.
    static func thresholdExposures(samples: [(date: Date, mgDl: Double)], days: Double,
                                   cadence: TimeInterval) -> [GlucoseReportThresholdExposure] {
        let limits: [(mgDl: Double, isLow: Bool)] = [
            (GlucoseReportClinicalConstants.veryLowMgDl, true),
            (GlucoseReportClinicalConstants.timeInRangeLowMgDl, true),
            (GlucoseReportClinicalConstants.timeInRangeHighMgDl, false),
            (GlucoseReportClinicalConstants.veryHighMgDl, false)
        ]
        return limits.map { limit in
            let runs = GlucoseReportEpisodes.excursions(samples, isLow: limit.isLow, limit: limit.mgDl, cadence: cadence)
            let minutes = runs.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
            return GlucoseReportThresholdExposure(
                limitMgDl: limit.mgDl,
                isLow: limit.isLow,
                episodes: runs.count,
                perDay: days > 0 ? Double(runs.count) / days : 0,
                hoursPerDay: days > 0 ? minutes / 60 / days : 0,
                averageMinutes: runs.isEmpty ? 0 : Int((minutes / Double(runs.count)).rounded()))
        }
    }

    /// Share of a day (of its part up to the end of the report, so of the running day so far) covered by readings.
    static func coveragePercentage(of summary: GlucoseReportDailySummary, periodEnd: Date,
                                   calendar: Calendar = .current) -> Double {
        let nextDay = calendar.date(byAdding: .day, value: 1, to: summary.date) ?? summary.date.addingTimeInterval(86_400)
        let minutes = min(nextDay, periodEnd).timeIntervalSince(summary.date) / 60
        guard minutes > 0 else { return 0 }
        return min(100, Double(summary.measuredMinutes) / minutes * 100)
    }
}

// MARK: - CSV export

/// How a CSV file is written. A spreadsheet in a region with a decimal comma expects ";" between
/// fields, so the two choices go together.
struct GlucoseCSVFormat: Equatable {
    let delimiter: String
    let decimalSeparator: String

    static let decimalPoint = GlucoseCSVFormat(delimiter: ",", decimalSeparator: ".")
    static let decimalComma = GlucoseCSVFormat(delimiter: ";", decimalSeparator: ",")

    static func forLocale(_ locale: Locale) -> GlucoseCSVFormat {
        locale.decimalSeparator == "," ? .decimalComma : .decimalPoint
    }
}

struct GlucoseCSVReading {
    let date: Date
    let mgDl: Double
    /// The sensor value before calibration, adjustment and smoothing; nil when none was stored.
    var rawMgDl: Double? = nil
    /// The value after calibration, before adjustment and smoothing.
    var calibratedMgDl: Double? = nil
}

struct GlucoseCSVCalibration {
    let date: Date
    /// The entered fingerstick value.
    let meterMgDl: Double
    /// The sensor value it was compared with and the curve fitted with it; nil when no curve was fitted.
    let sensorMgDl: Double?
    let slope: Double?
    let interceptMgDl: Double?
}

struct GlucoseCSVTreatment {
    let date: Date
    let type: TreatmentType
    /// As stored: mg/dL for a BG check, otherwise units, grams or minutes.
    let value: Double
    /// `TreatmentEntry.valueSecondary`, meaningful for basal rates only.
    let durationMinutes: Double
    let notes: String?
    let source: String?
}

/// Turns readings and treatments into CSV rows for a spreadsheet or a doctor.
/// Dates are local time, with the offset from UTC in its own column.
struct GlucoseCSVBuilder {
    /// Excel needs the byte order mark to read the file as UTF-8.
    static let byteOrderMark = "\u{FEFF}"

    let usesMgDl: Bool
    let format: GlucoseCSVFormat
    private let dayFormatter: DateFormatter
    private let timeFormatter: DateFormatter
    private let offsetFormatter: DateFormatter

    init(usesMgDl: Bool, format: GlucoseCSVFormat, timeZone: TimeZone = .current) {
        self.usesMgDl = usesMgDl
        self.format = format

        func formatter(_ dateFormat: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = dateFormat
            return formatter
        }

        dayFormatter = formatter("yyyy-MM-dd")
        timeFormatter = formatter("HH:mm:ss")
        offsetFormatter = formatter("xxx")
    }

    func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    var glucoseHeader: String {
        let unit = usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return row([
            Texts_Common.csvDate,
            Texts_Common.csvTime,
            String(format: Texts_Common.csvGlucoseColumnFormat, unit),
            Texts_Common.csvUTCOffset,
            String(format: Texts_Common.csvRawColumnFormat, unit),
            String(format: Texts_Common.csvCalibratedColumnFormat, unit)
        ].map(textField))
    }

    var calibrationHeader: String {
        let unit = usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return row([
            Texts_Common.csvDate,
            Texts_Common.csvTime,
            String(format: Texts_Common.csvMeterColumnFormat, unit),
            String(format: Texts_Common.csvSensorColumnFormat, unit),
            Texts_Common.csvSlope,
            String(format: Texts_Common.csvInterceptColumnFormat, unit),
            Texts_Common.csvUTCOffset
        ].map(textField))
    }

    var treatmentHeader: String {
        row([
            Texts_Common.csvDate,
            Texts_Common.csvTime,
            Texts_Common.csvType,
            Texts_Common.csvValue,
            Texts_Common.csvUnit,
            Texts_Common.csvDuration,
            Texts_Common.csvNotes,
            Texts_Common.csvSource,
            Texts_Common.csvUTCOffset
        ].map(textField))
    }

    func line(_ reading: GlucoseCSVReading) -> String {
        row([
            day(reading.date),
            timeFormatter.string(from: reading.date),
            glucose(reading.mgDl),
            offsetFormatter.string(from: reading.date),
            reading.rawMgDl.map(glucose) ?? "",
            reading.calibratedMgDl.map(glucose) ?? ""
        ])
    }

    func line(_ calibration: GlucoseCSVCalibration) -> String {
        row([
            day(calibration.date),
            timeFormatter.string(from: calibration.date),
            glucose(calibration.meterMgDl),
            calibration.sensorMgDl.map(glucose) ?? "",
            calibration.slope.map(amount) ?? "",
            // In the file's unit too, so that glucose = slope x sensor value + intercept holds.
            calibration.interceptMgDl.map { amount($0.mgDlToMmol(mgDl: usesMgDl)) } ?? "",
            offsetFormatter.string(from: calibration.date)
        ])
    }

    func line(_ treatment: GlucoseCSVTreatment) -> String {
        let value: String
        var unit = treatment.type.unit()
        var duration = ""

        switch treatment.type {
        case .BgCheck:
            value = glucose(treatment.value)
            unit = usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        case .SiteChange, .SensorStart, .PumpBatteryChange, .Note:
            value = ""
        case .Basal, .AutomaticBasal:
            value = amount(treatment.value)
            duration = amount(treatment.durationMinutes)
        default:
            value = amount(treatment.value)
        }

        return row([
            day(treatment.date),
            timeFormatter.string(from: treatment.date),
            textField(treatment.type.asString()),
            value,
            textField(unit),
            duration,
            textField(treatment.notes ?? ""),
            textField(treatment.source ?? ""),
            offsetFormatter.string(from: treatment.date)
        ])
    }

    /// Free text: quoted when needed, and never read by a spreadsheet as a formula.
    func textField(_ text: String) -> String {
        var field = text
        if let first = field.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) {
            field = "'" + field
        }

        let needsQuotes = field.contains(where: { $0 == "\"" || $0.isNewline }) || field.contains(format.delimiter)
        guard needsQuotes else { return field }

        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func glucose(_ mgDl: Double) -> String {
        localised(mgDl.mgDlToMmolAndToString(mgDl: usesMgDl))
    }

    /// Up to three decimals without trailing zeros: 4, 10.5, 0.05.
    private func amount(_ value: Double) -> String {
        var text = String(format: "%.3f", value)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return localised(text)
    }

    private func localised(_ number: String) -> String {
        number.replacingOccurrences(of: ".", with: format.decimalSeparator)
    }

    private func row(_ fields: [String]) -> String {
        fields.joined(separator: format.delimiter) + "\r\n"
    }
}
