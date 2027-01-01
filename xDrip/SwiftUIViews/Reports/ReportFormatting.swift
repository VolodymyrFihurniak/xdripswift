//
//  ReportFormatting.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation

/// Shared unit, number and date formatting for on-screen and PDF reports.
enum GlucoseReportFormatting {
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter
    }()

    static func glucose(_ mgDlValue: Double, usesMgDl: Bool) -> String {
        mgDlValue.mgDlToMmolAndToString(mgDl: usesMgDl) + " " + (usesMgDl ? "mg/dL" : "mmol/L")
    }

    static func axisGlucose(_ mgDlValue: Double, usesMgDl: Bool) -> String {
        mgDlValue.mgDlToMmolAndToString(mgDl: usesMgDl)
    }

    // Convert before rounding. Home keeps its shorter unit label to fit the statistics row.
    static func gmi(_ percentage: Double, usesIFCC: Bool, compactUnit: Bool = false, locale: Locale = .current) -> String {
        guard percentage > 0 else { return "-" }
        let value = GlucoseReportClinicalMath.gmiValue(percentage, usesIFCC: usesIFCC)
        let suffix = usesIFCC ? (compactUnit ? " mmol" : " mmol/mol") : "%"
        return number(value, decimalPlaces: usesIFCC ? 0 : 1, locale: locale) + suffix
    }

    static func percentage(_ value: Double, decimals: Int = 0) -> String {
        "\(value.round(toDecimalPlaces: decimals).stringWithoutTrailingZeroes)%"
    }

    /// Formats a percentage that has already been allocated as part of a complete distribution.
    /// Callers displaying several mutually exclusive buckets must use this overload rather than
    /// independently rounding their exact `Double` values.
    static func percentage(_ value: Int) -> String {
        "\(value)%"
    }

    static func number(_ value: Double, decimalPlaces: Int, locale: Locale = .current) -> String {
        value.formatted(
            .number
                .locale(locale)
                .precision(.fractionLength(decimalPlaces))
        )
    }

    static func date(_ date: Date, language: GlucoseReportLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    static func dateTime(_ date: Date, language: GlucoseReportLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func day(_ date: Date, language: GlucoseReportLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter.string(from: date)
    }

    /// The days of a report, "18–31 грудня 2026 р."; `last` is the last day itself, not the midnight after it.
    static func dateInterval(from first: Date, to last: Date, language: GlucoseReportLanguage, timeZone: TimeZone = .current) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = language.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: first, to: last)
    }

    static func compactDuration(_ duration: TimeInterval) -> String {
        (duration / 60).minutesToDaysAndHours()
    }

    /// Weekday and date of one day, "Mon, Dec 7".
    static func weekdayAndDay(_ date: Date, language: GlucoseReportLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    /// Full weekday name, capitalised; `weekday` is `Calendar`'s 1 (Sunday) to 7.
    static func weekdayName(_ weekday: Int, language: GlucoseReportLanguage) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = language.locale
        let symbols = calendar.standaloneWeekdaySymbols
        let name = symbols[max(0, weekday - 1) % symbols.count]
        return String(name.prefix(1)).uppercased(with: language.locale) + name.dropFirst()
    }

    /// The length of an episode: "2 год 5 хв" in Ukrainian, "2h 5m" in the other report languages.
    static func duration(minutes total: Int, language: GlucoseReportLanguage) -> String {
        let hours = total / 60
        let minutes = total % 60
        let hourUnit = language == .ukrainian ? " год" : "h"
        let minuteUnit = language == .ukrainian ? " хв" : "m"
        if hours == 0 { return "\(minutes)\(minuteUnit)" }
        if minutes == 0 { return "\(hours)\(hourUnit)" }
        return "\(hours)\(hourUnit) \(minutes)\(minuteUnit)"
    }

    /// Formats one bucket from a jointly allocated 1,440-minute day.
    /// Accepting minutes rather than a percentage prevents each report bucket from rounding its
    /// duration independently and guarantees that the three displayed durations total 24 hours.
    static func hoursPerDay(minutes totalMinutes: Int, language: GlucoseReportLanguage) -> String {
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if language == .ukrainian {
            return hours == 0 ? "\(minutes) хв/добу" : "\(hours) год \(minutes) хв/добу"
        }

        let daySuffix = language == .spanish ? "día" : "day"

        if hours == 0 {
            return "\(minutes)m/\(daySuffix)"
        }

        return "\(hours)h \(minutes)m/\(daySuffix)"
    }
}
