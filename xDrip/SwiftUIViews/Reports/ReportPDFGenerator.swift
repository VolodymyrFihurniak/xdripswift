//
//  ReportPDFGenerator.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UIKit

/// Renders report pages into a PDF stored in the app's Reports directory. The pages are composed by
/// `GlucoseReportPageComposer` at the end of this file.
@MainActor
final class GlucoseReportPDFGenerator {
    /// Generates every report page and returns the completed file URL.
    func generatePDF(configuration: GlucoseReportConfiguration, analytics: GlucoseReportAnalytics,
                     detail: GlucoseReportDetail, generatedAt: Date) async throws -> URL {
        let pages = GlucoseReportPage.plan(
            sections: configuration.sections,
            paperSize: configuration.paperSize,
            hasReadings: analytics.hasData,
            chartDayCount: detail.dayCharts.count,
            logDayCount: analytics.daysWithReadings.count,
            hasInsulinDelivery: analytics.aidAnalytics != nil,
            kind: configuration.kind,
            chartWeeks: detail.chartWeeks
        )
        let pageSize = configuration.paperSize.pageSize
        let reportsDirectory = try reportsDirectory()
        let fileURL = reportsDirectory
            .appendingPathComponent(fileName(configuration: configuration, analytics: analytics, generatedAt: generatedAt))
            .appendingPathExtension("pdf")

        var composer = GlucoseReportPageComposer(
            configuration: configuration,
            analytics: analytics,
            detail: detail,
            generatedAt: generatedAt,
            source: dataSourceDescription(language: configuration.language),
            application: ConstantsHomeView.applicationName + " " + Bundle.main.glucoseReportAppVersion,
            measure: { text, size, weight in
                Double(NSAttributedString(string: text, attributes: [.font: Self.font(size: size, weight: weight)]).size().width)
            }
        )
        let appIcon = UIImage(named: "AppIconPreview")

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        try renderer.writePDF(to: fileURL) { context in
            for (index, page) in pages.enumerated() {
                context.beginPage()

                // A long report has many pages; what one page needed is released before the next is drawn.
                autoreleasepool {
                    let marks = composer.compose(page, number: index + 1, count: pages.count)
                    let cgContext = context.cgContext
                    cgContext.saveGState()
                    // The pages are laid out on A4; another paper gets the same page, smaller and in the middle.
                    let scale = min(pageSize.width / GlucoseReportPageComposer.pageWidth, pageSize.height / GlucoseReportPageComposer.pageHeight)
                    cgContext.translateBy(x: (pageSize.width - GlucoseReportPageComposer.pageWidth * scale) / 2,
                                          y: (pageSize.height - GlucoseReportPageComposer.pageHeight * scale) / 2)
                    cgContext.scaleBy(x: scale, y: scale)
                    Self.draw(marks, in: cgContext, appIcon: appIcon)
                    cgContext.restoreGState()
                }
            }
        }

        return fileURL
    }

    private nonisolated static func font(size: Double, weight: GlucoseReportMark.Weight) -> UIFont {
        let fontWeight: UIFont.Weight
        switch weight {
        case .regular: fontWeight = .regular
        case .medium: fontWeight = .medium
        case .semibold: fontWeight = .semibold
        case .bold: fontWeight = .bold
        }
        // Digits of one width, so the columns of the tables line up.
        return .monospacedDigitSystemFont(ofSize: size, weight: fontWeight)
    }

    /// Draws the marks of a page as text and shapes, not as a picture, so the PDF stays sharp, small and searchable.
    private static func draw(_ marks: [GlucoseReportMark], in context: CGContext, appIcon: UIImage?) {
        func color(_ ink: GlucoseReportInk, opacity: Double = 1) -> UIColor {
            UIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: opacity)
        }
        func path(_ points: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points)
            return path
        }

        for mark in marks {
            switch mark {
            case let .text(string, x, baseline, size, weight, ink):
                let font = Self.font(size: size, weight: weight)
                // `draw(at:)` takes the top of the line, which is the ascender above the baseline.
                NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color(ink)])
                    .draw(at: CGPoint(x: x, y: baseline - font.ascender))

            case let .fill(points, ink, opacity):
                context.setFillColor(color(ink, opacity: opacity).cgColor)
                context.addPath(path(points))
                context.closePath()
                context.fillPath()

            case let .panel(rect, radius, fill, stroke, width):
                let corner = min(radius, rect.width / 2, rect.height / 2)
                let shape = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                if let fill {
                    context.setFillColor(color(fill).cgColor)
                    context.addPath(shape)
                    context.fillPath()
                }
                if let stroke {
                    context.setStrokeColor(color(stroke).cgColor)
                    context.setLineWidth(width)
                    context.addPath(shape)
                    context.strokePath()
                }

            case let .line(points, ink, width, dash, isRound):
                context.saveGState()
                context.setStrokeColor(color(ink).cgColor)
                context.setLineWidth(width)
                context.setLineCap(isRound ? .round : .butt)
                context.setLineJoin(isRound ? .round : .miter)
                if !dash.isEmpty { context.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) }) }
                context.addPath(path(points))
                context.strokePath()
                context.restoreGState()

            case let .circle(center, radius, fill, stroke, width):
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                if let fill {
                    context.setFillColor(color(fill).cgColor)
                    context.fillEllipse(in: rect)
                }
                if let stroke {
                    context.setStrokeColor(color(stroke).cgColor)
                    context.setLineWidth(width)
                    context.strokeEllipse(in: rect)
                }

            case let .hatch(points, lines, width):
                context.saveGState()
                context.addPath(path(points))
                context.closePath()
                context.clip()
                context.setStrokeColor(UIColor.white.cgColor)
                context.setLineWidth(width)
                for line in lines {
                    context.move(to: line.0)
                    context.addLine(to: line.1)
                }
                context.strokePath()
                context.restoreGState()

            case let .clipped(rect, inner):
                context.saveGState()
                context.clip(to: rect)
                draw(inner, in: context, appIcon: appIcon)
                context.restoreGState()

            case let .appIcon(rect):
                guard let appIcon else { continue }
                context.saveGState()
                context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.215, cornerHeight: rect.width * 0.215, transform: nil))
                context.clip()
                appIcon.draw(in: rect)
                context.restoreGState()
            }
        }
    }

    /// The sensor, or the service the readings come from.
    private func dataSourceDescription(language: GlucoseReportLanguage) -> String {
        if UserDefaults.standard.isMaster {
            // Sibionics 1 and 2 share one transmitter type; the sensor description names the variant.
            if UserDefaults.standard.cgmTransmitterType == .sibionics2,
               let description = UserDefaults.standard.activeSensorDescription {
                return description
            }
            return UserDefaults.standard.cgmTransmitterType?.displayName ?? language.text(.storedCGMReadings)
        }
        return UserDefaults.standard.followerDataSourceType.description
    }

    private func reportsDirectory() throws -> URL {
        let documentsDirectory = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let reportsDirectory = documentsDirectory.appendingPathComponent("Reports", isDirectory: true)
        try FileManager.default.createDirectory(at: reportsDirectory, withIntermediateDirectories: true)
        return reportsDirectory
    }

    private func safeFileName(_ value: String) -> String {
        let allowedCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_–,’"))
        let sanitized = value.unicodeScalars.map { scalar -> String in
            // Dates come with narrow and unbreakable spaces.
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return " " }
            return allowedCharacters.contains(scalar) ? String(scalar) : "-"
        }.joined()
        return sanitized.trimmingCharacters(in: CharacterSet(charactersIn: " -"))
    }

    /// "Name, Звіт про глюкозу 18–31 грудня 2026 р, 19-31", in the language of the report. With the time it was made, so that
    /// a second report of the same days does not take the place of the first.
    private func fileName(configuration: GlucoseReportConfiguration, analytics: GlucoseReportAnalytics, generatedAt: Date) -> String {
        let firstDay = analytics.dailySummaries.first?.date ?? analytics.periodStart
        let lastDay = analytics.dailySummaries.last?.date ?? analytics.periodEnd.addingTimeInterval(-1)
        let isUkrainian = configuration.language == .ukrainian
        let title: String
        switch configuration.kind {
        case .doctor: title = isUkrainian ? "Звіт про глюкозу" : "Glucose report"
        case .personal: title = isUkrainian ? "Мої дні, глюкоза" : "My days, glucose"
        }
        let days = GlucoseReportFormatting.dateInterval(from: firstDay, to: lastDay, language: configuration.language)
        let time = Calendar.current.dateComponents([.hour, .minute], from: generatedAt)
        let madeAt = String(format: "%02d-%02d", time.hour ?? 0, time.minute ?? 0)
        // A file name has 255 bytes, and a letter of a Ukrainian name takes two.
        return [String(configuration.patientName.prefix(30)), title + " " + days, madeAt]
            .map(safeFileName)
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

extension Bundle {
    var glucoseReportAppVersion: String {
        guard let shortVersion = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !shortVersion.isEmpty else {
            return "-"
        }

        return shortVersion
    }
}

// MARK: - Page drawing

// Everything from here to the end of the file is plain Foundation: a page is composed as a list of marks in points on
// an A4 page and drawn by `GlucoseReportPDFGenerator.draw` above, so the text of the PDF stays text and the layout can
// be checked without a phone.

/// A colour of the report. The five ranges also differ in grey and in hatching, so a black and white print keeps them apart.
struct GlucoseReportInk: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    init(_ hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    static let text = GlucoseReportInk(0x14181D)
    static let secondary = GlucoseReportInk(0x4B5560)
    static let faint = GlucoseReportInk(0x6B7580)
    static let limit = GlucoseReportInk(0x7C8792)
    static let outline = GlucoseReportInk(0x98A2AC)
    static let rule = GlucoseReportInk(0xC9D0D7)
    static let panel = GlucoseReportInk(0xEEF1F4)
    static let strongPanel = GlucoseReportInk(0xDFE5EA)
    static let title = GlucoseReportInk(0x16324A)
    static let good = GlucoseReportInk(0x1D6B3A)
    static let white = GlucoseReportInk(0xFFFFFF)

    static let veryLow = GlucoseReportInk(0x5E0D17)
    static let low = GlucoseReportInk(0xC23A32)
    static let inRange = GlucoseReportInk(0xBFE0C8)
    static let targetBand = GlucoseReportInk(0xE6F3E9)
    static let high = GlucoseReportInk(0xF0B548)
    static let veryHigh = GlucoseReportInk(0xA95400)

    static let outerBand = GlucoseReportInk(0xCFD6DD)
    static let innerBand = GlucoseReportInk(0x93A3B3)
    static let bar = GlucoseReportInk(0x8796A5)
    static let insulin = GlucoseReportInk(0x9FB0C0)
    static let carbs = GlucoseReportInk(0xD5C3A6)
}

/// The five consensus ranges, from the lowest.
enum GlucoseReportBand: Int, CaseIterable {
    case veryLow, low, inRange, high, veryHigh

    var ink: GlucoseReportInk {
        switch self {
        case .veryLow: return .veryLow
        case .low: return .low
        case .inRange: return .inRange
        case .high: return .high
        case .veryHigh: return .veryHigh
        }
    }
}

/// One thing drawn on a page; lengths are in points, y grows downwards.
enum GlucoseReportMark {
    enum Weight {
        case regular, medium, semibold, bold
    }

    /// `x` is the left edge of the text, `baseline` the line it stands on.
    case text(String, x: Double, baseline: Double, size: Double, weight: Weight, ink: GlucoseReportInk)
    case fill([CGPoint], GlucoseReportInk, opacity: Double)
    case panel(CGRect, radius: Double, fill: GlucoseReportInk?, stroke: GlucoseReportInk?, width: Double)
    case line([CGPoint], GlucoseReportInk, width: Double, dash: [Double], isRound: Bool)
    case circle(CGPoint, radius: Double, fill: GlucoseReportInk?, stroke: GlucoseReportInk?, width: Double)
    /// White lines over the inside of a shape.
    case hatch([CGPoint], [(CGPoint, CGPoint)], width: Double)
    case clipped(CGRect, [GlucoseReportMark])
    case appIcon(CGRect)
}

/// Collects the marks of one page.
struct GlucoseReportCanvas {
    typealias Weight = GlucoseReportMark.Weight
    typealias Ink = GlucoseReportInk

    enum Align {
        case left, center, right
    }

    /// Width of a text in points at a size and weight.
    let measure: (String, Double, Weight) -> Double
    private(set) var marks: [GlucoseReportMark] = []

    init(measure: @escaping (String, Double, Weight) -> Double) {
        self.measure = measure
    }

    /// Draws one line of text with its top at `y`. `fit` is the room it has: a longer text is drawn smaller, down to
    /// 70 %, and then cut.
    mutating func text(_ string: String, _ x: Double, _ y: Double, _ size: Double, _ weight: Weight = .regular,
                       _ ink: Ink = .text, align: Align = .left, fit: Double? = nil) {
        guard !string.isEmpty else { return }
        var string = string
        var drawnSize = size
        var width = measure(string, size, weight)
        if let fit, width > fit {
            drawnSize = max(size * 0.7, size * fit / width)
            width = measure(string, drawnSize, weight)
            while width > fit + 0.5, string.count > 2 {
                string = String(string.dropLast(string.hasSuffix("…") ? 2 : 1)).trimmingCharacters(in: .whitespaces) + "…"
                width = measure(string, drawnSize, weight)
            }
        }
        let left: Double
        switch align {
        case .left: left = x
        case .center: left = x - width / 2
        case .right: left = x - width
        }
        marks.append(.text(string, x: left, baseline: y + size * 0.965, size: drawnSize, weight: weight, ink: ink))
    }

    /// Breaks a text into lines of at most `width` and returns the height it took.
    mutating func paragraph(_ string: String, _ x: Double, _ y: Double, _ size: Double, width: Double, _ ink: Ink = .secondary) -> Double {
        var lines: [String] = []
        for word in string.split(separator: " ") {
            if let last = lines.last, measure(last + " " + word, size, .regular) <= width {
                lines[lines.count - 1] = last + " " + word
            } else {
                lines.append(String(word))
            }
        }
        let lineHeight = size * 1.25
        for (index, line) in lines.enumerated() {
            text(line, x, y + Double(index) * lineHeight, size, .regular, ink)
        }
        return Double(lines.count) * lineHeight
    }

    mutating func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ ink: Ink, radius: Double = 0) {
        guard width > 0, height > 0 else { return }
        marks.append(.panel(CGRect(x: x, y: y, width: width, height: height), radius: radius, fill: ink, stroke: nil, width: 0))
    }

    mutating func frame(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ ink: Ink, radius: Double = 0, lineWidth: Double = 0.7) {
        marks.append(.panel(CGRect(x: x, y: y, width: width, height: height), radius: radius, fill: .white, stroke: ink, width: lineWidth))
    }

    mutating func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ ink: Ink = .rule, _ width: Double = 0.5, dash: [Double] = []) {
        marks.append(.line([CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)], ink, width: width, dash: dash, isRound: false))
    }

    mutating func polyline(_ points: [CGPoint], _ ink: Ink, _ width: Double) {
        guard let first = points.first else { return }
        if points.count == 1 {
            // A reading on its own would have no length to draw.
            marks.append(.circle(first, radius: width, fill: ink, stroke: nil, width: 0))
        } else {
            marks.append(.line(points, ink, width: width, dash: [], isRound: true))
        }
    }

    mutating func polygon(_ points: [CGPoint], _ ink: Ink, opacity: Double = 1) {
        guard points.count > 2 else { return }
        marks.append(.fill(points, ink, opacity: opacity))
    }

    mutating func circle(_ x: Double, _ y: Double, _ radius: Double, fill: Ink? = nil, stroke: Ink? = nil, width: Double = 0.8) {
        marks.append(.circle(CGPoint(x: x, y: y), radius: radius, fill: fill, stroke: stroke, width: width))
    }

    mutating func appIcon(_ x: Double, _ y: Double, _ side: Double) {
        marks.append(.appIcon(CGRect(x: x, y: y, width: side, height: side)))
    }

    mutating func clipped(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ draw: (inout GlucoseReportCanvas) -> Void) {
        guard width > 0, height > 0 else { return }
        var inner = GlucoseReportCanvas(measure: measure)
        draw(&inner)
        marks.append(.clipped(CGRect(x: x, y: y, width: width, height: height), inner.marks))
    }

    /// Diagonal white lines inside a shape; `rises` leans them like a slash.
    mutating func hatch(_ points: [CGPoint], spacing: Double, width: Double, rises: Bool) {
        guard points.count > 2, let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return }
        let height = bottom - top
        var lines: [(CGPoint, CGPoint)] = []
        var start = left - height
        while start < right {
            let upper = CGPoint(x: rises ? start + height : start, y: top)
            let lower = CGPoint(x: rises ? start : start + height, y: bottom)
            lines.append((upper, lower))
            start += spacing
        }
        marks.append(.hatch(points, lines, width: width))
    }

    /// A share of one of the five ranges: lows are solid, highs hatched, very highs hatched the other way and denser.
    mutating func share(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ band: GlucoseReportBand, spacing: Double = 3.2) {
        guard width > 0, height > 0 else { return }
        rect(x, y, width, height, band.ink)
        guard band == .high || band == .veryHigh, min(width, height) > 1.2 else { return }
        let corners = [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y), CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)]
        if band == .high {
            hatch(corners, spacing: spacing, width: 0.7, rises: true)
        } else {
            hatch(corners, spacing: spacing * 0.72, width: 0.6, rises: false)
        }
    }

    /// The five ranges side by side.
    mutating func shares(_ counts: GlucoseReportHourRanges, _ x: Double, _ y: Double, _ width: Double, _ height: Double, spacing: Double = 2.6) {
        guard counts.total > 0 else { return }
        var left = x
        for (band, count) in zip(GlucoseReportBand.allCases, counts.bands) {
            let part = width * Double(count) / Double(counts.total)
            share(left, y, part, height, band, spacing: spacing)
            left += part
        }
    }

    /// A tick, or a warning triangle when a target is missed: a different shape, not only a different colour.
    mutating func verdict(_ isGood: Bool, _ x: Double, _ y: Double) {
        if isGood {
            marks.append(.line([CGPoint(x: x, y: y + 5), CGPoint(x: x + 2.2, y: y + 7.4), CGPoint(x: x + 6.2, y: y + 2.4)],
                               .good, width: 1.5, dash: [], isRound: true))
        } else {
            polygon([CGPoint(x: x + 3.2, y: y + 1.2), CGPoint(x: x + 6.9, y: y + 8), CGPoint(x: x - 0.5, y: y + 8)], .veryLow)
            line(x + 3.2, y + 3.6, x + 3.2, y + 5.8, .white, 0.9)
            circle(x + 3.2, y + 7, 0.5, fill: .white)
        }
    }

    /// `count` filled circles of `total`; a longer period is a bar instead.
    mutating func dots(_ count: Int, of total: Int, _ x: Double, _ y: Double, _ ink: Ink) {
        if total <= 14 {
            for index in 0..<total {
                let center = x + Double(index) * 8.2 + 3
                if index < count {
                    circle(center, y + 4.8, 3, fill: ink)
                } else {
                    circle(center, y + 4.8, 2.6, stroke: .outline)
                }
            }
        } else {
            frame(x, y + 1.8, 112, 6, .outline, radius: 3)
            rect(x, y + 1.8, max(6, 112 * Double(count) / Double(total)), 6, ink, radius: 3)
        }
    }
}

extension GlucoseReportHourRanges {
    /// Counts in the order of `GlucoseReportBand`.
    var bands: [Int] { [veryLow, low, target, high, veryHigh] }

    /// Whole percentages below, in and above range that add up to 100.
    var wholeShares: [Int] {
        ProportionalIntegerAllocator.allocate([Double(veryLow + low), Double(target), Double(high + veryHigh)])
    }
}

/// Composes the pages of the report.
struct GlucoseReportPageComposer {
    static let pageWidth = 595.2
    static let pageHeight = 841.8

    let configuration: GlucoseReportConfiguration
    let analytics: GlucoseReportAnalytics
    let detail: GlucoseReportDetail
    let generatedAt: Date
    /// Where the readings come from, and the app with its version.
    let source: String
    let application: String
    let calendar: Calendar
    private(set) var canvas: GlucoseReportCanvas
    /// Where the content of the last composed page ended; the footer starts at `contentLimit`.
    private(set) var bottom = 0.0
    static let contentLimit = pageHeight - 52

    private let left = 34.0
    private var right: Double { Self.pageWidth - 34 }
    private var width: Double { Self.pageWidth - 68 }
    private var language: GlucoseReportLanguage { configuration.language }
    private var usesMgDl: Bool { analytics.usesMgDl }

    private typealias Limits = GlucoseReportClinicalConstants

    init(configuration: GlucoseReportConfiguration, analytics: GlucoseReportAnalytics, detail: GlucoseReportDetail, generatedAt: Date,
         source: String, application: String, calendar: Calendar = .current,
         measure: @escaping (String, Double, GlucoseReportMark.Weight) -> Double) {
        self.configuration = configuration
        self.analytics = analytics
        self.detail = detail
        self.generatedAt = generatedAt
        self.source = source
        self.application = application
        self.calendar = calendar
        canvas = GlucoseReportCanvas(measure: measure)
    }

    /// The marks of one page.
    mutating func compose(_ page: GlucoseReportPage, number: Int, count: Int) -> [GlucoseReportMark] {
        canvas = GlucoseReportCanvas(measure: canvas.measure)
        switch page {
        case .summary: bottom = summaryPage()
        case .lastSevenDays: bottom = lastSevenDaysPage()
        case .dailySummary: bottom = dailySummaryPage()
        case .patterns: bottom = patternsPage()
        case .dayCharts(let range): bottom = dayChartsPage(range)
        case .hourlyTables: bottom = hourlyTablesPage()
        case .dayLog(let range): bottom = dayLogPage(range)
        case .insulinDelivery: bottom = insulinDeliveryPage()
        case .personal: bottom = personalPage()
        }
        footer(number: number, count: count)
        return canvas.marks
    }

    // MARK: Words and numbers

    /// The report's own words are Ukrainian or English; every other report language reads the English ones.
    private func say(_ english: String, _ ukrainian: String) -> String {
        language == .ukrainian ? ukrainian : english
    }

    /// "1 день", "3 дні", "14 днів".
    private func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = count % 100, units = count % 10
        if units == 1, tens != 11 { return "\(count) \(one)" }
        if (2...4).contains(units), !(12...14).contains(tens) { return "\(count) \(few)" }
        return "\(count) \(many)"
    }

    private func number(_ value: Double, _ places: Int = 1) -> String {
        let plain = String(format: "%.\(places)f", value)
        let separator = language.locale.decimalSeparator ?? "."
        return separator == "." ? plain : plain.replacingOccurrences(of: ".", with: separator)
    }

    private func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    private func glucose(_ mgDl: Double) -> String {
        usesMgDl ? number(mgDl, 0) : number(mgDl.mgDlToMmol())
    }

    private var glucoseUnit: String {
        usesMgDl ? say("mg/dL", "мг/дл") : say("mmol/L", "ммоль/л")
    }

    private var insulinUnit: String { say("U", "Од") }
    private var gramUnit: String { say("g", "г") }

    /// The neighbour of a limit, so that "3.0–3.8" and "3.9–10.0" leave no value in two ranges.
    private func neighbour(_ mgDl: Double, _ step: Double) -> String {
        usesMgDl ? number(mgDl + step, 0) : number((mgDl.mgDlToMmol() * 10).rounded() / 10 + step / 10)
    }

    private func below(_ mgDl: Double) -> String { say("below ", "нижче ") + glucose(mgDl) }
    private func above(_ mgDl: Double) -> String { say("above ", "вище ") + glucose(mgDl) }
    private var rangeText: String { "\(glucose(Limits.timeInRangeLowMgDl))–\(glucose(Limits.timeInRangeHighMgDl))" }

    private func limits(of band: GlucoseReportBand) -> String {
        switch band {
        case .veryLow: return below(Limits.veryLowMgDl)
        case .low: return "\(glucose(Limits.veryLowMgDl))–\(neighbour(Limits.timeInRangeLowMgDl, -1))"
        case .inRange: return rangeText
        case .high: return "\(neighbour(Limits.timeInRangeHighMgDl, 1))–\(glucose(Limits.veryHighMgDl))"
        case .veryHigh: return above(Limits.veryHighMgDl)
        }
    }

    private func name(of band: GlucoseReportBand) -> String {
        switch band {
        case .veryLow: return say("Very low", "Дуже низько")
        case .low: return configuration.text(.low)
        case .inRange: return configuration.text(.inRange)
        case .high: return configuration.text(.high)
        case .veryHigh: return say("Very high", "Дуже високо")
        }
    }

    private func gmi(_ percentage: Double) -> (value: String, unit: String) {
        let value = GlucoseReportClinicalMath.gmiValue(percentage, usesIFCC: configuration.usesIFCC)
        return configuration.usesIFCC ? (number(value, 0), say("mmol/mol", "ммоль/моль")) : (number(value), "%")
    }

    private func gmiText(_ averageMgDl: Double) -> String {
        let parts = gmi(GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: averageMgDl))
        return parts.unit == "%" ? parts.value + "%" : "\(parts.value) \(parts.unit)"
    }

    private func duration(_ minutes: Int) -> String {
        GlucoseReportFormatting.duration(minutes: minutes, language: language)
    }

    private func clock(_ hour: Int) -> String { String(format: "%02d:00", hour == 24 ? 24 : hour % 24) }
    private func clock(minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    // MARK: Dates

    private func text(_ date: Date, template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    private func dayAndMonth(_ date: Date) -> String { text(date, template: "dMMMM") }
    private func dayNumber(_ date: Date) -> String { "\(calendar.component(.day, from: date))" }

    private func shortWeekday(_ date: Date) -> String { shortWeekday(calendar.component(.weekday, from: date)) }

    private func shortWeekday(_ weekday: Int) -> String {
        var named = Calendar(identifier: .gregorian)
        named.locale = language.locale
        let symbols = named.shortStandaloneWeekdaySymbols
        return symbols[(weekday - 1) % symbols.count]
    }

    private func weekday(_ date: Date) -> String {
        GlucoseReportFormatting.weekdayName(calendar.component(.weekday, from: date), language: language)
    }

    private func isWeekend(_ date: Date) -> Bool { calendar.isDateInWeekend(date) }

    /// Weekdays from the first day of the person's week.
    private var weekdaysInOrder: [Int] { (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 } }

    /// 0 for the first day of the week.
    private func column(of date: Date) -> Int {
        (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
    }

    private func minuteOfDay(_ date: Date) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    private func interval(_ first: Date, _ last: Date) -> String {
        GlucoseReportFormatting.dateInterval(from: first, to: last, language: language, timeZone: calendar.timeZone)
    }

    // MARK: The period

    private var firstDay: Date { analytics.dailySummaries.first?.date ?? calendar.startOfDay(for: analytics.periodStart) }
    private var lastDay: Date { analytics.dailySummaries.last?.date ?? analytics.periodEnd.addingTimeInterval(-1) }
    private var period: String { interval(firstDay, lastDay) }
    private var dayCount: Int { max(1, configuration.window?.dayCount ?? configuration.period.rawValue) }
    private var days: [GlucoseReportDailySummary] { analytics.daysWithReadings }

    private var total: GlucoseReportHourRanges {
        analytics.hourlyRanges.reduce(GlucoseReportHourRanges(), +)
    }

    private func outOf(_ count: Int) -> String {
        say("\(count) of \(dayCount) days", "\(count) з \(dayCount) днів")
    }

    /// Top of the glucose axis for some days: at least 300 mg/dL, and above their highest reading.
    private func ceiling(of charts: [GlucoseReportDayChart]) -> Double {
        let highest = charts.flatMap { $0.segments.joined().map(\.mgDl) }.max() ?? 0
        return min(450, max(300, ((highest * 1.04) / 10).rounded(.up) * 10))
    }

    // MARK: Headings, footer

    private mutating func largeHeader(_ title: String) {
        canvas.text(title, left, 26, 20, .bold, .title, fit: 320)
        canvas.text(period + ", " + say("\(dayCount) full days", plural(dayCount, "повний день", "повні дні", "повних днів")), left, 51, 10.5, .medium)
        let name = configuration.patientName.isEmpty ? say("No name given", "Ім’я не вказано") : configuration.patientName
        canvas.text(name, right, 28, 12, .semibold, configuration.patientName.isEmpty ? .secondary : .text, align: .right, fit: 200)
        if !configuration.patientID.isEmpty {
            canvas.text("ID " + configuration.patientID, right, 44, 8, .regular, .secondary, align: .right, fit: 200)
        }
        let created = configuration.text(.generatedFormat, GlucoseReportFormatting.dateTime(generatedAt, language: language))
        canvas.text(configuration.text(.cgmSource) + ": " + source + ". " + created, right, 55, 8, .regular, .secondary, align: .right, fit: 255)
        canvas.line(left, 71, right, 71, .title, 1.2)
    }

    private mutating func header(_ title: String, _ note: String) {
        canvas.text(title, left, 26, 16, .bold, .title, fit: 330)
        canvas.text(configuration.patientName, right, 26.5, 8.5, .semibold, align: .right, fit: 180)
        canvas.text(period, right, 37, 8, .regular, .secondary, align: .right)
        canvas.text(note, left, 46, 8.5, .regular, .secondary, fit: width)
        canvas.line(left, 60, right, 60, .title, 1)
    }

    private mutating func heading(_ title: String, _ y: Double, _ note: String = "", x: Double? = nil) {
        canvas.text(title, x ?? left, y, 11.5, .bold, .title)
        canvas.text(note, right, y + 2.5, 8, .regular, .secondary, align: .right, fit: width - 190)
    }

    private mutating func footer(number: Int, count: Int) {
        let height = Self.pageHeight
        canvas.line(left, height - 50, right, height - 50)
        var x = left
        for band in GlucoseReportBand.allCases {
            let label = limits(of: band)
            canvas.share(x, height - 44, 11, 7, band, spacing: 2.4)
            canvas.text(label, x + 14, height - 45, 7.2, .regular, .secondary)
            x += 24 + canvas.measure(label, 7.2, .regular)
        }
        canvas.text(glucoseUnit, right, height - 45, 7.2, .regular, .secondary, align: .right)
        canvas.appIcon(left, height - 32, 9)
        canvas.text(application + ". " + say("Sensor readings stored on the phone. Not a replacement for a laboratory HbA1c.",
                                             "Дані сенсора, збережені на телефоні. Не замінює аналіз HbA1c."),
                    left + 13, height - 32, 7.2, .regular, .faint, fit: width - 80)
        canvas.text(say("\(number) of \(count)", "\(number) з \(count)"), right, height - 32, 8, .semibold, .secondary, align: .right)
    }

    private mutating func noReadings(_ y: Double) -> Double {
        canvas.text(say("There are no readings in this period.", "За цей період немає показників."), left, y, 11)
        return y + 14
    }

    // MARK: Chart of a day

    private struct Axes {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let top: Double
        static let bottom = 40.0

        func x(_ minute: Double) -> Double { x + width * minute / 1440 }
        func y(_ mgDl: Double) -> Double {
            y + height * (1 - (min(top, max(Self.bottom, mgDl)) - Self.bottom) / (top - Self.bottom))
        }
        func point(_ minute: Double, _ mgDl: Double) -> CGPoint { CGPoint(x: x(minute), y: y(mgDl)) }
    }

    /// The parts of a trace past a limit, closed along the limit.
    private func excursions(_ segment: [GlucoseReportDayChart.Point], past limit: Double, isLow: Bool, axes: Axes) -> [[CGPoint]] {
        func isPast(_ value: Double) -> Bool { isLow ? value < limit : value > limit }
        var shapes: [[CGPoint]] = []
        var current: [CGPoint] = []
        for (index, point) in segment.enumerated() {
            let minute = Double(point.minuteOfDay)
            if index > 0, isPast(point.mgDl) != isPast(segment[index - 1].mgDl) {
                let previous = segment[index - 1]
                let part = (limit - previous.mgDl) / (point.mgDl - previous.mgDl)
                let crossing = Double(previous.minuteOfDay) + (minute - Double(previous.minuteOfDay)) * part
                current.append(axes.point(crossing, limit))
                if !isPast(point.mgDl) {
                    shapes.append(current)
                    current = []
                }
            } else if isPast(point.mgDl), current.isEmpty {
                current.append(axes.point(minute, limit))
            }
            if isPast(point.mgDl) { current.append(axes.point(minute, point.mgDl)) }
        }
        if let last = segment.last, !current.isEmpty {
            current.append(axes.point(Double(last.minuteOfDay), limit))
            shapes.append(current)
        }
        return shapes.filter { $0.count > 2 }
    }

    /// The glucose of one day (or of an average day) with its target range; values past the limits are filled.
    @discardableResult
    private mutating func dayChart(_ segments: [[GlucoseReportDayChart.Point]], x: Double, y: Double, width: Double, height: Double,
                                   top: Double, hours: [Int] = [0, 6, 12, 18, 24], lineWidth: Double = 1, hatching: Double = 2.8,
                                   gapLabel: Double? = nil) -> Axes {
        let axes = Axes(x: x, y: y, width: width, height: height, top: top)
        let low = Limits.timeInRangeLowMgDl, high = Limits.timeInRangeHighMgDl
        canvas.rect(x, axes.y(high), width, axes.y(low) - axes.y(high), .targetBand)
        for hour in hours {
            canvas.line(axes.x(Double(hour * 60)), y, axes.x(Double(hour * 60)), y + height, .rule, 0.4)
        }
        canvas.line(x, axes.y(low), x + width, axes.y(low), .limit, 0.6)
        canvas.line(x, axes.y(high), x + width, axes.y(high), .limit, 0.6)
        for segment in segments {
            for shape in excursions(segment, past: low, isLow: true, axes: axes) { canvas.polygon(shape, .low) }
            for shape in excursions(segment, past: high, isLow: false, axes: axes) {
                canvas.polygon(shape, .high)
                canvas.hatch(shape, spacing: hatching, width: 0.7, rises: true)
            }
        }
        for segment in segments {
            canvas.polyline(segment.map { axes.point(Double($0.minuteOfDay), $0.mgDl) }, .text, lineWidth)
        }
        if let gapLabel {
            var edges = [0.0]
            for segment in segments {
                edges.append(Double(segment.first?.minuteOfDay ?? 0))
                edges.append(Double(segment.last?.minuteOfDay ?? 0))
            }
            edges.append(1440)
            let words = say("no data", "немає даних")
            for index in stride(from: 0, to: edges.count - 1, by: 2) {
                let start = axes.x(edges[index]), end = axes.x(edges[index + 1])
                if end - start > canvas.measure(words, gapLabel, .regular) + 6 {
                    canvas.text(words, (start + end) / 2, axes.y(118) - 4, gapLabel, .regular, .faint, align: .center)
                }
            }
        }
        return axes
    }

    private func chart(of day: Date) -> GlucoseReportDayChart? {
        detail.dayCharts.last { $0.date == day }
    }

    private func wholeShares(of day: Date) -> [Int]? {
        days.last { $0.date == day }.map(\.ranges.wholeShares)
    }

    // MARK: Summary

    private mutating func summaryPage() -> Double {
        largeHeader(say("Glucose report", "Звіт про глюкозу"))
        guard analytics.hasData else { return noReadings(90) }
        rangesAndTargets(82)
        typicalDay(284)
        return latestDays(532)
    }

    private mutating func rangesAndTargets(_ top: Double) {
        let counts = total
        let shares = ProportionalIntegerAllocator.allocate(counts.bands.map(Double.init), total: 1000).map { Double($0) / 10 }
        let minutes = ProportionalIntegerAllocator.allocate(counts.bands.map(Double.init), total: 1440)
        let y = top + 20
        let barHeight = 170.0

        heading(say("Time in ranges", "Час у діапазонах"), top)
        // The bar, the highest range on top, with a line from each part to its figures.
        let rows: [(band: GlucoseReportBand, y: Double)] = [(.veryHigh, y - 2), (.high, y + 24), (.inRange, y + 72), (.low, y + 121), (.veryLow, y + 147)]
        var upper = y
        for row in rows {
            let index = row.band.rawValue
            let height = barHeight * Double(counts.bands[index]) / Double(max(counts.total, 1))
            canvas.share(left, upper, 44, height, row.band, spacing: 4)
            canvas.line(left + 45, upper + height / 2, left + 58, row.y + 9, .limit, 0.6)
            upper += height

            let x = left + 62
            let isTarget = row.band == .inRange
            canvas.text(name(of: row.band), x, row.y, isTarget ? 10 : 9, .semibold, fit: isTarget ? 58 : 68)
            canvas.text(limits(of: row.band), x, row.y + 12, 7.8, .regular, .secondary, fit: 68)
            canvas.text(number(shares[index]) + "%", x + 112, row.y + (isTarget ? -1 : 1), isTarget ? 15 : 11.5, .bold, align: .right)
            canvas.text(duration(minutes[index]), x + 176, row.y + 3, 8, .regular, .secondary, align: .right, fit: 58)
            switch row.band {
            case .veryLow: target(shares[index] < 1, say("under 1%", "до 1%"), x + 184, row.y + 3)
            case .inRange: target(shares[index] > 70, say("over 70%", "понад 70%"), x + 184, row.y + 3)
            case .veryHigh: target(shares[index] < 5, say("under 5%", "до 5%"), x + 184, row.y + 3)
            case .low, .high: break
            }
        }
        let low = shares[0] + shares[1], high = shares[3] + shares[4]
        let sums: [(y: Double, title: String, share: Double, minutes: Int, isGood: Bool, target: String)] = [
            (y + 50, say("All ", "Разом ") + above(Limits.timeInRangeHighMgDl), high, minutes[3] + minutes[4], high < 24.95, say("under 25%", "до 25%")),
            (y + 100, say("All ", "Разом ") + below(Limits.timeInRangeLowMgDl), low, minutes[0] + minutes[1], low < 3.95, say("under 4%", "до 4%"))
        ]
        for sum in sums {
            let x = left + 62
            canvas.rect(x - 3, sum.y - 2, 262, 14, .panel, radius: 3)
            canvas.text(sum.title, x, sum.y, 8.5, .semibold, fit: 78)
            canvas.text(number(sum.share) + "%", x + 112, sum.y - 0.5, 9.5, .bold, align: .right)
            canvas.text(duration(sum.minutes), x + 176, sum.y + 0.5, 8, .regular, .secondary, align: .right, fit: 58)
            target(sum.isGood, sum.target, x + 184, sum.y)
        }
        figures(y)
    }

    private mutating func target(_ isGood: Bool, _ text: String, _ x: Double, _ y: Double) {
        canvas.verdict(isGood, x, y)
        canvas.text(text, x + 10, y + 0.5, 8, fit: min(66, right - x - 10))
    }

    private mutating func figures(_ y: Double) {
        struct Row {
            let title: String
            let value: String
            var note = ""
            var isGood: Bool?
            var isPart = false
        }
        let tight = ProportionalIntegerAllocator.allocate(
            [analytics.tightRangeDistribution.low, analytics.tightRangeDistribution.target, analytics.tightRangeDistribution.high])
        let tightMinutes = ProportionalIntegerAllocator.allocate(
            [analytics.tightRangeDistribution.low, analytics.tightRangeDistribution.target, analytics.tightRangeDistribution.high], total: 1440)
        let estimate = gmi(analytics.gmiPercentage)
        let variability = (analytics.coefficientOfVariation * 10).rounded() / 10
        let capture = analytics.dataCapturePercentage.rounded()
        let tightHigh = Limits.timeInTightRangeHighMgDl
        let rows = [
            Row(title: configuration.text(.averageGlucose), value: glucose(analytics.averageMgDl), note: glucoseUnit),
            Row(title: say("GMI, estimate of HbA1c", "GMI, оцінка HbA1c"), value: estimate.unit == "%" ? estimate.value + "%" : estimate.value,
                note: estimate.unit == "%" ? "" : estimate.unit),
            Row(title: say("Variability, CV", "Мінливість, КВ"), value: number(variability) + "%", note: say("up to 36%", "до 36%"),
                isGood: variability <= Limits.coefficientOfVariationTargetPercentage),
            Row(title: say("Days with data", "Днів із даними"), value: "\(days.count)", note: say("14 or more", "від 14"), isGood: days.count >= 14),
            Row(title: configuration.text(.dataCapture), value: percent(capture), note: say("70% or more", "від 70%"),
                isGood: capture >= Limits.minimumDataCapturePercentage),
            Row(title: configuration.text(.readings), value: "\(analytics.sampleCount)",
                note: say("\(Int(analytics.readingsPerDay.rounded())) a day", "\(Int(analytics.readingsPerDay.rounded())) на добу")),
            Row(title: say("Tight range ", "Вузький діапазон ") + "\(glucose(Limits.timeInTightRangeLowMgDl))–\(glucose(tightHigh))",
                value: "\(tight[1])%", note: duration(tightMinutes[1])),
            Row(title: above(tightHigh), value: "\(tight[2])%", note: duration(tightMinutes[2]), isPart: true),
            Row(title: below(Limits.timeInTightRangeLowMgDl), value: "\(tight[0])%", note: duration(tightMinutes[0]), isPart: true)
        ]

        let x = left + 331
        canvas.text(say("Figures and targets", "Показники й цілі"), x, y - 20, 11.5, .bold, .title, fit: right - x)
        for (index, row) in rows.enumerated() {
            let rowY = y - 4 + Double(index) * 19.4
            let ink: GlucoseReportInk = row.isPart ? .secondary : .text
            if index > 0 { canvas.line(x, rowY, right, rowY, .rule, row.isPart ? 0.25 : 0.5) }
            canvas.text(row.title, x + (row.isPart ? 8 : 0), rowY + 5, 8, .regular, ink, fit: 104)
            canvas.text(row.value, x + 140, rowY + 3.2, 10.5, .bold, ink, align: .right)
            if let isGood = row.isGood {
                target(isGood, row.note, x + 147, rowY + 4.6)
            } else {
                canvas.text(row.note, right, rowY + 5, 7.6, .regular, .secondary, align: .right, fit: 52)
            }
        }
    }

    /// Smoothed percentiles in runs without a hole in the readings; midnight is drawn only when both of its sides have some.
    private var profileRuns: [[GlucoseReportAGPPoint]] {
        let points = analytics.agpPoints.sorted { $0.minuteOfDay < $1.minuteOfDay }
        guard let first = points.first, let last = points.last else { return [] }
        let wraps = first.minuteOfDay <= 45 && last.minuteOfDay >= 1395
        var runs: [[GlucoseReportAGPPoint]] = []
        for point in GlucoseReportAGPDisplayPoints.smoothedDisplayPoints(from: points) {
            if !wraps, point.minuteOfDay == 0 || point.minuteOfDay == 1440 { continue }
            if let previous = runs.last?.last, point.minuteOfDay - previous.minuteOfDay <= 60 {
                runs[runs.count - 1].append(point)
            } else {
                runs.append([point])
            }
        }
        return runs
    }

    private mutating func typicalDay(_ top: Double) {
        heading(say("A typical day", "Типова доба"), top,
                say("all \(days.count) days laid over each other (AGP)", "усі дні з даними (\(days.count)), накладені один на одного (AGP)"))
        let y = top + 19, height = 194.0
        let x = left + 22, chartWidth = width - 68
        let runs = profileRuns
        let highest = runs.joined().map(\.p95MgDl).max() ?? 0
        let axes = Axes(x: x, y: y, width: chartWidth, height: height, top: min(450, max(300, (highest * 1.04 / 10).rounded(.up) * 10)))
        let low = Limits.timeInRangeLowMgDl, high = Limits.timeInRangeHighMgDl

        canvas.rect(x, axes.y(high), chartWidth, axes.y(low) - axes.y(high), .targetBand)
        for hour in stride(from: 0, through: 24, by: 3) {
            let hourX = axes.x(Double(hour * 60))
            canvas.line(hourX, y, hourX, y + height, .rule, hour % 6 == 0 ? 0.6 : 0.3)
            canvas.text(clock(hour), hourX, y + height + 3, 7.2, .regular, .secondary, align: .center)
        }
        if runs.isEmpty {
            canvas.text(configuration.text(.insufficientAGPData), x + chartWidth / 2, axes.y(118) - 5, 9, .regular, .secondary, align: .center, fit: chartWidth)
        }

        func band(_ run: [GlucoseReportAGPPoint], _ lower: KeyPath<GlucoseReportAGPPoint, Double>, _ upper: KeyPath<GlucoseReportAGPPoint, Double>) -> [CGPoint] {
            run.map { axes.point(Double($0.minuteOfDay), $0[keyPath: upper]) }
                + run.reversed().map { axes.point(Double($0.minuteOfDay), $0[keyPath: lower]) }
        }
        for run in runs {
            let outer = band(run, \.p5MgDl, \.p95MgDl), inner = band(run, \.p25MgDl, \.p75MgDl)
            canvas.polygon(outer, .outerBand)
            canvas.polygon(inner, .innerBand)
            canvas.clipped(x, y, chartWidth, axes.y(high) - y) { canvas in
                canvas.polygon(outer, .high, opacity: 0.55)
                canvas.polygon(inner, .high)
                canvas.hatch(outer, spacing: 4, width: 0.8, rises: true)
            }
            canvas.clipped(x, axes.y(low), chartWidth, y + height - axes.y(low)) { canvas in
                canvas.polygon(outer, .low)
            }
        }
        canvas.line(x, axes.y(low), x + chartWidth, axes.y(low), .text, 0.9)
        canvas.line(x, axes.y(high), x + chartWidth, axes.y(high), .text, 0.9)
        for (limit, isMain) in [(Limits.veryLowMgDl, false), (low, true), (high, true), (Limits.veryHighMgDl, false)] {
            if !isMain { canvas.line(x, axes.y(limit), x + chartWidth, axes.y(limit)) }
            canvas.text(glucose(limit), x - 4, axes.y(limit) - 4.6, isMain ? 8.4 : 7.2, isMain ? .bold : .regular, isMain ? .text : .secondary, align: .right)
        }
        for run in runs {
            canvas.polyline(run.map { axes.point(Double($0.minuteOfDay), $0.medianMgDl) }, .text, 2.4)
        }
        if let end = runs.last?.last {
            let edge = axes.x(Double(end.minuteOfDay))
            let names: [(String, Double)] = [("95%", end.p95MgDl), ("75%", end.p75MgDl), (say("median", "медіана"), end.medianMgDl), ("25%", end.p25MgDl), ("5%", end.p5MgDl)]
            for (index, item) in names.enumerated() {
                let labelY = axes.y(end.medianMgDl) + Double(index - 2) * 10.5
                canvas.line(edge + 1, axes.y(item.1), edge + 8, labelY, .limit, 0.5)
                canvas.text(item.0, edge + 10, labelY - 4.6, 7.6, index == 2 ? .bold : .regular, fit: max(20, right - edge - 10))
            }
        }
        canvas.text(say("Thick line: half of the readings at that hour are above it, half below. Dark band: the middle half of the readings, light band: 9 of 10.",
                        "Товста лінія: половина показників о цій годині вища за неї, половина нижча. Темна смуга: середня половина показників, світла: 9 із 10."),
                    left, y + height + 15, 7.6, .regular, .secondary, fit: width)
    }

    /// Small charts of the latest two weeks, each under its weekday.
    private mutating func latestDays(_ top: Double) -> Double {
        let shown = Array(analytics.dailySummaries.suffix(14))
        heading(dayCount > 14 ? say("The last 14 days", "Останні 14 днів") : say("Every day", "Кожен день"), top,
                say("figure on the right: time in range ", "число праворуч: час у діапазоні ") + rangeText)
        var y = top + 17
        let gap = 7.0, cell = (width - 6 * gap) / 7
        for (index, weekday) in weekdaysInOrder.enumerated() {
            canvas.text(shortWeekday(weekday), left + Double(index) * (cell + gap), y, 7.6, .semibold, .secondary)
        }
        y += 10
        let ceiling = self.ceiling(of: shown.compactMap { chart(of: $0.date) })
        var row = 0
        for (index, day) in shown.enumerated() {
            let column = self.column(of: day.date)
            if index > 0, column == 0 { row += 1 }
            let x = left + Double(column) * (cell + gap), rowY = y + Double(row) * 67
            let isNamed = index == 0 || calendar.component(.day, from: day.date) == 1
            canvas.text(isNamed ? dayAndMonth(day.date) : dayNumber(day.date), x, rowY, 7.6, .semibold, fit: cell - 24)
            if let shares = wholeShares(of: day.date) {
                canvas.text("\(shares[1])%", x + cell, rowY, 7.6, .semibold, align: .right)
            }
            dayChart(chart(of: day.date)?.segments ?? [], x: x, y: rowY + 11, width: cell, height: 50, top: ceiling, hours: [0, 12, 24],
                     lineWidth: 0.8, hatching: 2, gapLabel: day.sampleCount == 0 ? 7 : nil)
        }
        return y + Double(row + 1) * 67
    }

    // MARK: Last seven days

    private mutating func lastSevenDaysPage() -> Double {
        header(say("The last 7 days", "Останні 7 днів"),
               say("The highest and the lowest reading of a day are named when they are out of range. Below the chart: logged carbs, g.",
                   "Підписано найвищий і найнижчий показник дня, якщо він поза діапазоном. Унизу: записані вуглеводи, г."))
        guard analytics.hasData else { return noReadings(80) }
        let shown = Array(analytics.dailySummaries.suffix(7))
        let ceiling = self.ceiling(of: shown.compactMap { chart(of: $0.date) })
        let chartX = left + 58, chartWidth = width - 150, height = 70.0
        var y = 84.0
        for hour in stride(from: 0, through: 24, by: 6) {
            canvas.text(clock(hour), chartX + chartWidth * Double(hour) / 24, y - 12, 7.2, .regular, .secondary, align: .center)
        }
        for day in shown {
            if isWeekend(day.date) { canvas.rect(left - 4, y - 3, width + 8, 91, .panel, radius: 4) }
            canvas.text(weekday(day.date), left, y + 10, 8.6, .semibold, fit: 48)
            canvas.text(dayAndMonth(day.date), left, y + 22, 8, .regular, .secondary, fit: 48)
            let segments = chart(of: day.date)?.segments ?? []
            let axes = dayChart(segments, x: chartX, y: y, width: chartWidth, height: height, top: ceiling,
                                hours: Array(stride(from: 0, through: 24, by: 3)), lineWidth: 1.1, gapLabel: 7)
            for limit in [Limits.timeInRangeLowMgDl, Limits.timeInRangeHighMgDl] {
                canvas.text(glucose(limit), chartX - 3, axes.y(limit) - 4, 6.4, .regular, .secondary, align: .right)
            }
            extremes(of: Array(segments.joined()), axes: axes)
            meals(of: day.date, axes: axes, y: y + height)

            if let shares = wholeShares(of: day.date) {
                let rows = [(say("Average", "Середня"), glucose(day.averageMgDl)), (configuration.text(.inRange), "\(shares[1])%"),
                            (configuration.text(.low), "\(shares[0])%"), (configuration.text(.high), "\(shares[2])%")]
                for (index, row) in rows.enumerated() {
                    let rowY = y + 3 + Double(index) * 14.5
                    canvas.text(row.0, right - 80, rowY + 1, 8, .regular, .secondary, fit: 48)
                    canvas.text(row.1, right - 2, rowY, index == 1 ? 10.5 : 9, index == 1 ? .bold : .semibold, align: .right)
                }
            }
            y += 98
        }
        return y
    }

    private mutating func extremes(of points: [GlucoseReportDayChart.Point], axes: Axes) {
        if let highest = points.max(by: { $0.mgDl < $1.mgDl }), highest.mgDl > Limits.timeInRangeHighMgDl {
            let x = min(max(axes.x(Double(highest.minuteOfDay)), axes.x + 10), axes.x + axes.width - 10)
            canvas.text(glucose(highest.mgDl), x, axes.y(highest.mgDl) - 10, 7.6, .bold, align: .center)
        }
        if let lowest = points.min(by: { $0.mgDl < $1.mgDl }), lowest.mgDl < Limits.timeInRangeLowMgDl {
            // Beside the low, after glucose is back in range, so that the figure does not cover it.
            let back = points.first { $0.minuteOfDay > lowest.minuteOfDay && $0.mgDl >= Limits.timeInRangeLowMgDl }
            let x = axes.x(Double((back ?? lowest).minuteOfDay)) + 3
            let y = axes.y(Limits.timeInRangeLowMgDl) + 1.2
            if x + 18 < axes.x + axes.width {
                canvas.text(glucose(lowest.mgDl), x, y, 7.6, .bold)
            } else {
                let start = points.last { $0.minuteOfDay < lowest.minuteOfDay && $0.mgDl >= Limits.timeInRangeLowMgDl }
                canvas.text(glucose(lowest.mgDl), axes.x(Double((start ?? lowest).minuteOfDay)) - 3, y, 7.6, .bold, align: .right)
            }
        }
    }

    private mutating func meals(of day: Date, axes: Axes, y: Double) {
        var free = -Double.infinity
        for meal in detail.meals where calendar.startOfDay(for: meal.date) == day {
            let x = axes.x(Double(minuteOfDay(meal.date)))
            canvas.polygon([CGPoint(x: x, y: y + 2), CGPoint(x: x + 2.6, y: y + 6.4), CGPoint(x: x - 2.6, y: y + 6.4)], .secondary)
            let label = "\(Int(meal.grams.rounded())) \(gramUnit)"
            let labelWidth = canvas.measure(label, 7, .regular)
            if x + 5 >= free, x + 5 + labelWidth <= axes.x + axes.width + 10 {
                canvas.text(label, x + 5, y + 0.5, 7, .regular, .secondary)
                free = x + 5 + labelWidth + 5
            }
        }
    }

    // MARK: Daily summaries and trends

    /// One column of the daily summary page: a day, a calendar week or a month.
    private struct Group {
        var days: [GlucoseReportDailySummary]

        var ranges: GlucoseReportHourRanges { days.reduce(GlucoseReportHourRanges()) { $0 + $1.ranges } }
        var count: Int { ranges.total }
        var averageMgDl: Double {
            count > 0 ? days.reduce(0) { $0 + $1.averageMgDl * Double($1.ranges.total) } / Double(count) : 0
        }
        /// From the days' own averages and spreads, so that no reading has to be kept.
        var variability: Double {
            guard count > 0, averageMgDl > 0 else { return 0 }
            let average = averageMgDl
            let squares = days.reduce(0.0) { sum, day in
                let offset = day.averageMgDl - average
                return sum + Double(day.ranges.total) * (day.standardDeviationMgDl * day.standardDeviationMgDl + offset * offset)
            }
            return (squares / Double(count)).squareRoot() / average * 100
        }
    }

    private enum Grouping {
        case day, week, month
    }

    /// A column a day up to a month, a week up to half a year, a month beyond.
    private var grouping: Grouping { dayCount <= 31 ? .day : dayCount <= 190 ? .week : .month }

    private var groups: [Group] {
        var result: [Group] = []
        var key: Date?
        for day in analytics.dailySummaries {
            let start: Date
            switch grouping {
            case .day: start = day.date
            case .week: start = GlucoseReportDetail.weekStart(of: day.date, calendar: calendar)
            case .month: start = calendar.dateInterval(of: .month, for: day.date)?.start ?? day.date
            }
            if start == key { result[result.count - 1].days.append(day) } else { result.append(Group(days: [day])) }
            key = start
        }
        return result
    }

    private mutating func dailySummaryPage() -> Double {
        let note: String
        switch grouping {
        case .day: note = say("One column is a day.", "Один стовпчик: один день.")
        case .week: note = say("One column is a calendar week, named by its first day in the period.", "Один стовпчик: календарний тиждень, підписаний першим днем у періоді.")
        case .month: note = say("One column is a month.", "Один стовпчик: один місяць.")
        }
        header(say("Daily summaries and changes", "Підсумки днів і зміни"), note)
        guard analytics.hasData else { return noReadings(80) }
        let groups = self.groups
        var y = rangeColumns(groups, 72)
        y = notableDays(y)
        y = comparison(y)
        return trends(groups, y)
    }

    private mutating func rangeColumns(_ groups: [Group], _ top: Double) -> Double {
        heading(say("Time in each range", "Скільки часу в якому діапазоні"), top,
                say("target: over 70% in range, under 4% below, under 25% above", "ціль: понад 70% у діапазоні, до 4% нижче, до 25% вище"))
        var y = top + 22
        let labels = 58.0, height = 186.0
        let column = (width - labels) / Double(groups.count)
        let margin = min(3.5, column * 0.14)
        // Narrow columns have room for the figure alone; then the sign stands in the title of the row.
        let isNarrow = column < 26
        let sign = isNarrow ? "" : "%"
        for share in [0, 50, 100] {
            let lineY = y + height * (1 - Double(share) / 100)
            canvas.line(left + labels, lineY, right, lineY)
            canvas.text("\(share)%", left + labels - 5, lineY - 4.5, 7.2, .regular, .secondary, align: .right)
        }
        for (index, group) in groups.enumerated() where group.count > 0 {
            let x = left + labels + Double(index) * column + margin, barWidth = column - 2 * margin
            var lower = y + height
            for (band, count) in zip(GlucoseReportBand.allCases, group.ranges.bands) {
                let part = height * Double(count) / Double(group.count)
                lower -= part
                canvas.share(x, lower, barWidth, part, band)
                if band == .inRange, part > 12 {
                    canvas.text("\(group.ranges.wholeShares[1])\(sign)", x + barWidth / 2, lower + part / 2 - 5, 8.4, .bold, align: .center, fit: barWidth)
                }
            }
        }
        y += height + 5

        for (index, group) in groups.enumerated() {
            guard let first = group.days.first?.date else { continue }
            let x = left + labels + (Double(index) + 0.5) * column
            let names: (String, String)
            switch grouping {
            case .day:
                names = (shortWeekday(first), dayNumber(first))
                if isWeekend(first) { canvas.rect(x - column / 2 + 1, y - 2, column - 2, 82, .panel, radius: 3) }
            case .week: names = (dayNumber(first), text(first, template: "MMM"))
            case .month: names = (text(first, template: "LLL"), text(first, template: "yyyy"))
            }
            canvas.text(names.0, x, y, 8, .semibold, align: .center, fit: column - 1)
            canvas.text(names.1, x, y + 10, 8, .regular, .secondary, align: .center, fit: column - 1)
        }
        y += 23

        let shares = groups.map(\.ranges.wholeShares)
        let unit = isNarrow ? ", %" : ""
        let rows: [(title: String, cells: [(text: String, isMissed: Bool)])] = [
            (say("Average", "Середня"), groups.map { (glucose($0.averageMgDl), false) }),
            (configuration.text(.cv) + unit, groups.map { ("\(Int($0.variability.rounded()))\(sign)", $0.variability.rounded() > Limits.coefficientOfVariationTargetPercentage) }),
            (below(Limits.timeInRangeLowMgDl) + unit, shares.map { ("\($0[0])\(sign)", $0[0] >= 4) }),
            (above(Limits.timeInRangeHighMgDl) + unit, shares.map { ("\($0[2])\(sign)", $0[2] >= 25) })
        ]
        for row in rows {
            canvas.line(left, y - 1, right, y - 1, .rule, 0.4)
            canvas.text(capitalized(row.title), left, y + 1, 8, .semibold, fit: labels - 4)
            for (index, cell) in row.cells.enumerated() where groups[index].count > 0 {
                canvas.text(cell.text, left + labels + (Double(index) + 0.5) * column, y + 1, 8, cell.isMissed ? .bold : .regular,
                            align: .center, fit: column - 1)
            }
            y += 13.5
        }
        let note: String
        switch grouping {
        case .day: note = say("Bold: the day missed the target.", "Жирним: день поза ціллю.")
        case .week: note = say("Bold: the week missed the target.", "Жирним: тиждень поза ціллю.")
        case .month: note = say("Bold: the month missed the target.", "Жирним: місяць поза ціллю.")
        }
        canvas.text(note, left, y + 2, 7.4, .regular, .secondary)
        return y + 20
    }

    /// Days measured well enough to be called the best or the highest; all days when there are none.
    private var measuredDays: [GlucoseReportDailySummary] {
        let measured = days.filter {
            GlucoseReportDetail.coveragePercentage(of: $0, periodEnd: analytics.periodEnd, calendar: calendar) >= Limits.minimumDataCapturePercentage
        }
        return measured.isEmpty ? days : measured
    }

    private mutating func notableDays(_ y: Double) -> Double {
        let measured = measuredDays
        guard let best = measured.max(by: { $0.targetPercentage < $1.targetPercentage }),
              let lowest = measured.min(by: { $0.averageMgDl < $1.averageMgDl }),
              let highest = measured.max(by: { $0.averageMgDl < $1.averageMgDl }) else { return y }
        let tiles = [
            (say("Most time in range", "Найбільше часу в діапазоні"), "\(dayAndMonth(best.date)), \(best.ranges.wholeShares[1])%"),
            (say("Lowest average", "Найнижча середня"), "\(dayAndMonth(lowest.date)), \(glucose(lowest.averageMgDl))"),
            (say("Highest average", "Найвища середня"), "\(dayAndMonth(highest.date)), \(glucose(highest.averageMgDl))")
        ]
        // The last tile counts the days, also where the columns above are weeks or months.
        let count = 158.0, tile = (width - count - 24) / 3
        for (index, item) in tiles.enumerated() {
            let x = left + Double(index) * (tile + 8)
            canvas.rect(x, y, tile, 32, .panel, radius: 4)
            canvas.text(item.0, x + 8, y + 5, 7.8, .regular, .secondary, fit: tile - 16)
            canvas.text(item.1, x + 8, y + 16, 10, .bold, fit: tile - 16)
        }
        let good = measured.filter { $0.targetPercentage >= GlucoseReportFinding.goodDayPercent }.count
        let rough = measured.filter { $0.targetPercentage < GlucoseReportFinding.roughDayPercent }.count
        let counts = [
            (say("In range 70% or more", "У діапазоні від 70%"), say("\(good) of \(measured.count) days", "\(good) із " + plural(measured.count, "дня", "днів", "днів"))),
            (say("In range under 50%", "У діапазоні до 50%"), say("\(rough) of \(measured.count) days", "\(rough) із " + plural(measured.count, "дня", "днів", "днів")))
        ]
        canvas.rect(right - count, y, count, 32, .panel, radius: 4)
        for (index, item) in counts.enumerated() {
            let rowY = y + 4.5 + Double(index) * 12.5
            canvas.text(item.0, right - count + 8, rowY + 0.6, 7.8, .regular, .secondary, fit: count - 76)
            canvas.text(item.1, right - 8, rowY, 8.6, .bold, align: .right, fit: 58)
        }
        return y + 46
    }

    /// The same number of days before the period, when they have enough readings.
    private mutating func comparison(_ top: Double) -> Double {
        // A longer period is not compared (`GlucoseAdvancedAnalytics.maximumComparisonDays`).
        guard dayCount <= GlucoseAdvancedAnalytics.maximumComparisonDays else { return top }
        var y = top
        heading(say("Against the \(dayCount) days before", "Проти попередніх \(dayCount) днів"), y)
        y += 19
        guard let previous = analytics.advancedMetrics?.comparison?.previous else {
            canvas.text(say("There are not enough readings before this period to compare with.", "Показників до цього періоду замало, щоб порівняти."),
                        left, y, 8.5, .regular, .secondary)
            return y + 24
        }
        let counts = total
        let shares = ProportionalIntegerAllocator.allocate(counts.bands.map(Double.init), total: 1000).map { Double($0) / 10 }
        let before = ProportionalIntegerAllocator.allocate([previous.lowPercent, previous.inRangePercent, previous.highPercent], total: 1000).map { Double($0) / 10 }
        let firstBefore = calendar.date(byAdding: .day, value: -dayCount, to: firstDay) ?? firstDay
        let lastBefore = calendar.date(byAdding: .day, value: -1, to: firstDay) ?? firstDay
        let rows = [
            ["", say("Average", "Середня"), configuration.text(.gmi), configuration.text(.cv), capitalized(below(Limits.timeInRangeLowMgDl)),
             configuration.text(.inRange), capitalized(above(Limits.timeInRangeHighMgDl))],
            [period, glucose(analytics.averageMgDl), gmiText(analytics.averageMgDl), number(analytics.coefficientOfVariation) + "%",
             number(shares[0] + shares[1]) + "%", number(shares[2]) + "%", number(shares[3] + shares[4]) + "%"],
            [interval(firstBefore, lastBefore), glucose(previous.averageMgDl), gmiText(previous.averageMgDl), number(previous.cvPercent) + "%",
             number(before[0]) + "%", number(before[1]) + "%", number(before[2]) + "%"]
        ]
        let firstColumn = 122.0, column = (width - firstColumn) / 6
        for (rowIndex, row) in rows.enumerated() {
            for (index, value) in row.enumerated() {
                canvas.text(value, index == 0 ? left : left + firstColumn + Double(index) * column, y + 2, rowIndex == 0 ? 7.8 : 8.8,
                            rowIndex == 0 ? .semibold : rowIndex == 1 ? .bold : .regular, rowIndex == 0 ? .secondary : .text,
                            align: index == 0 ? .left : .right, fit: index == 0 ? firstColumn + 4 : column - 4)
            }
            y += 14
            canvas.line(left, y - 0.5, right, y - 0.5, .rule, rowIndex == 0 ? 0.8 : 0.4)
        }
        return y + 14
    }

    private func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased(with: language.locale) + text.dropFirst()
    }

    private struct TrendValue {
        /// Days from the start of the period to the middle of the value, and the days it stands for.
        let middle: Double
        let span: Double
        let value: Double
    }

    private mutating func trends(_ groups: [Group], _ top: Double) -> Double {
        let half = (width - 22) / 2, second = left + half + 22
        // The closures that name the values read this copy while the page is drawn on.
        let page = self
        func value(_ group: Group, _ make: (Group) -> Double) -> TrendValue? {
            guard group.count > 0, let first = group.days.first?.date, let last = group.days.last?.date else { return nil }
            let start = Double(calendar.dateComponents([.day], from: firstDay, to: first).day ?? 0)
            let end = Double(calendar.dateComponents([.day], from: firstDay, to: last).day ?? 0) + 1
            return TrendValue(middle: (start + end) / 2, span: end - start, value: make(group))
        }
        func treatment(_ make: (GlucoseReportTrendPoint) -> Double?) -> [TrendValue] {
            let interval = Double(analytics.trendPoints.first.map { $0.interval == .daily ? 1 : $0.interval == .threeDay ? 3 : 7 } ?? 1)
            return analytics.trendPoints.compactMap { point in
                make(point).map {
                    let middle = point.date.timeIntervalSince(analytics.periodStart) / 86_400
                    // The last stretch of a period can be shorter than the others.
                    let span = min(interval, 2 * middle, 2 * (Double(dayCount) - middle) + 0.05)
                    return TrendValue(middle: middle, span: max(0.5, span), value: $0)
                }
            }
        }

        let averages = groups.compactMap { value($0) { $0.averageMgDl } }
        let variability = groups.compactMap { value($0) { $0.variability } }
        let insulin = treatment { $0.averageTDDPerDay }
        let carbs = treatment { $0.averageCarbsPerDay }
        let lowest = averages.map(\.value).min() ?? 100, highest = averages.map(\.value).max() ?? 200
        let step = usesMgDl ? 50.0 : 2.0.mmolToMgdl()
        let floor = (lowest * 0.97 / step).rounded(.down) * step, roof = max(floor + step, (highest * 1.03 / step).rounded(.up) * step)
        let per: String
        switch grouping {
        case .day: per = say("per day", "за день")
        case .week: per = say("per week", "за тиждень")
        case .month: per = say("per month", "за місяць")
        }
        trend(say("Average glucose ", "Середня глюкоза ") + per, say("GMI in brackets", "у дужках GMI"), averages, floor ... roof, x: left, y: top, width: half,
              axis: { page.glucose($0) }, label: { "\(page.glucose($0)) (\(page.gmiText($0)))" })
        let widest = variability.map(\.value).max() ?? 0
        trend(say("Variability, CV", "Мінливість, КВ"), say("target up to 36%", "ціль до 36%"), variability, 0 ... max(60, (widest / 10).rounded(.up) * 10),
              x: second, y: top, width: half, target: Limits.coefficientOfVariationTargetPercentage, axis: { page.percent($0) }, label: { page.percent($0) })
        guard !insulin.isEmpty || !carbs.isEmpty else { return top + 118 }

        func nice(_ values: [TrendValue], _ steps: [Double]) -> Double {
            let highest = (values.map(\.value).max() ?? 1) * 1.12
            return steps.first { $0 >= highest } ?? highest
        }
        let y = top + 128
        func meanNote(_ values: [TrendValue], _ places: Int) -> String {
            let days = values.reduce(0) { $0 + $1.span }
            return say("average ", "у середньому ") + number(values.reduce(0) { $0 + $1.value * $1.span } / max(days, 1), places)
        }
        if !insulin.isEmpty {
            trend(analytics.trendInsulinIncludesBasal ? say("Insulin per day, U", "Добова доза інсуліну, Од") : say("Boluses per day, U", "Болюси за день, Од"),
                  meanNote(insulin, 1), insulin, 0 ... nice(insulin, [10, 20, 30, 50, 80, 100, 150, 200, 300]), x: left, y: y, width: half, isBar: true,
                  axis: { page.number($0, 0) }, label: { page.number($0) })
        }
        if !carbs.isEmpty {
            trend(say("Carbs per day, g", "Вуглеводи за день, г"), meanNote(carbs, 0), carbs, 0 ... nice(carbs, [50, 100, 150, 200, 300, 400, 600, 1000]),
                  x: second, y: y, width: half, isBar: true, axis: { page.number($0, 0) }, label: { page.number($0, 0) })
        }
        return y + 118
    }

    private mutating func trend(_ title: String, _ note: String, _ values: [TrendValue], _ range: ClosedRange<Double>, x: Double, y: Double, width: Double,
                                target: Double? = nil, isBar: Bool = false, axis: (Double) -> String, label: (Double) -> String) {
        canvas.text(title, x, y, 9.2, .bold, .title, fit: width - 70)
        canvas.text(note, x + width, y + 1, 7.6, .regular, .secondary, align: .right, fit: 90)
        let chartX = x + 22, chartWidth = width - 22, chartY = y + 18, height = 84.0
        func lineY(_ value: Double) -> Double {
            chartY + height * (1 - (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound))
        }
        func lineX(_ day: Double) -> Double { chartX + chartWidth * day / Double(dayCount) }
        for edge in [range.lowerBound, range.upperBound] {
            canvas.line(chartX, lineY(edge), x + width, lineY(edge))
            canvas.text(axis(edge), chartX - 4, lineY(edge) - 4.3, 7, .regular, .secondary, align: .right)
        }
        if let target {
            canvas.line(chartX, lineY(target), x + width, lineY(target), .text, 0.8, dash: [4, 2.5])
            canvas.text(axis(target), chartX - 4, lineY(target) - 4.3, 7, .bold, align: .right)
        }
        if isBar {
            for item in values {
                let barWidth = max(1, chartWidth * item.span / Double(dayCount) - min(4, chartWidth / Double(values.count) * 0.25))
                canvas.rect(lineX(item.middle) - barWidth / 2, lineY(item.value), barWidth, lineY(range.lowerBound) - lineY(item.value), .bar)
            }
        } else {
            canvas.polyline(values.map { CGPoint(x: lineX($0.middle), y: lineY($0.value)) }, .title, 1.6)
            for item in values { canvas.circle(lineX(item.middle), lineY(item.value), 1.8, fill: .title) }
        }
        // The first and the last value are written out, above or below the line, whichever is nearer and free.
        for item in [values.first, values.count > 1 ? values.last : nil].compactMap({ $0 }) {
            let text = label(item.value)
            let half = canvas.measure(text, 7.7, .bold) / 2
            let center = min(max(lineX(item.middle), chartX + half), x + width - half)
            var beside = values.filter { abs(lineX($0.middle) - center) <= half + 5 }.map { lineY($0.value) } + [lineY(item.value)]
            // The line itself, where it runs in or out over the edge of the words.
            if !isBar {
                for (first, second) in zip(values, values.dropFirst()) where second.middle > first.middle {
                    for edge in [center - half - 3, center + half + 3] where lineX(first.middle) < edge && edge < lineX(second.middle) {
                        let part = (edge - lineX(first.middle)) / (lineX(second.middle) - lineX(first.middle))
                        beside.append(lineY(first.value) + (lineY(second.value) - lineY(first.value)) * part)
                    }
                }
            }
            if let target, abs(lineY(target) - lineY(item.value)) < 14 { beside.append(lineY(target)) }
            let over = (beside.min() ?? 0) - 12, under = (beside.max() ?? 0) + 4.5
            let isUnder = !isBar && under + 9 < chartY + height && (over < chartY - 5 || under - lineY(item.value) < lineY(item.value) - over - 9)
            canvas.text(text, center, isUnder ? under : over, 7.7, .bold, align: .center)
        }
        // Dates at even steps, the first one with its month.
        let marks = min(5, dayCount)
        var lastMonth: Int?
        for mark in 0..<marks {
            let offset = marks == 1 ? 0 : Int((Double(mark) * Double(dayCount - 1) / Double(marks - 1)).rounded())
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay) else { continue }
            let month = calendar.component(.month, from: date)
            let name = month == lastMonth ? dayNumber(date) : text(date, template: "dMMM")
            lastMonth = month
            let half = canvas.measure(name, 7, .regular) / 2
            canvas.text(name, min(max(lineX(Double(offset) + 0.5), chartX + half), x + width - half), chartY + height + 3, 7, .regular, .secondary, align: .center)
        }
    }

    // MARK: Patterns and episodes

    private mutating func patternsPage() -> Double {
        header(say("Patterns and episodes", "Закономірності та епізоди"),
               say("Counted from the readings and the logged carbs. Something to look at, not a diagnosis.",
                   "Пораховано з показників і записаних вуглеводів. Це привід придивитися, а не діагноз."))
        var y = recurring(72)
        y = dayParts(y)
        y = hoursPastLimits(y)
        y = episodes(y)
        return weekdays(y)
    }

    private mutating func recurring(_ top: Double) -> Double {
        heading(say("What repeats", "Що повторюється"), top,
                say("on at least 3 days in the same two hours", "щонайменше 3 дні в ті самі дві години"))
        var y = top + 20
        let rows = analytics.insights.recurringLows.map { ($0, true) } + analytics.insights.recurringHighs.map { ($0, false) }
        if rows.isEmpty {
            canvas.text(say("Nothing repeated on 3 days or more.", "Нічого не повторювалося 3 дні чи більше."), left, y, 9.5)
            return y + 22
        }
        for (item, isLow) in rows {
            canvas.rect(left, y - 2, width, 19, .panel, radius: 4)
            canvas.share(left + 6, y + 2, 12, 10, isLow ? .low : .veryHigh, spacing: 2.6)
            canvas.text(isLow ? say("Low glucose", "Низька глюкоза") : say("Very high glucose", "Дуже висока глюкоза"), left + 25, y + 1.5, 10, .semibold, fit: 138)
            canvas.text(say("starts at ", "початок о ") + twoHours(item), left + 170, y + 1.5, 10, fit: 142)
            canvas.dots(item.days, of: dayCount, left + 318, y + 2.6, isLow ? .low : .veryHigh)
            canvas.text(outOf(item.days), right - 8, y + 1.5, 10, .bold, align: .right, fit: 82)
            y += 22
        }
        return y + 4
    }

    private func twoHours(_ item: GlucoseReportInsights.RecurringEpisodes) -> String {
        "\(clock(item.startHour))–\(clock(item.startHour + GlucoseReportInsights.blockHours))"
    }

    private func name(of part: GlucoseReportDayPart) -> String {
        switch part {
        case .night: return say("Night", "Ніч")
        case .morning: return say("Morning", "Ранок")
        case .afternoon: return say("Afternoon", "День")
        case .evening: return say("Evening", "Вечір")
        }
    }

    private func name(of meal: GlucoseReportInsights.Meal) -> String {
        switch meal {
        case .breakfast: return say("Breakfast", "Сніданок")
        case .lunch: return say("Lunch", "Обід")
        case .dinner: return say("Dinner", "Вечеря")
        }
    }

    private mutating func dayParts(_ top: Double) -> Double {
        let half = (width - 10) / 2, second = left + half + 10
        canvas.text(say("Average by time of day", "Середня за частинами доби"), left, top, 9, .bold, .title)
        canvas.text(say("Rise after meals, on average", "Наскільки підіймається після їжі"), second, top, 9, .bold, .title)
        let y = top + 14
        for (index, part) in GlucoseReportDayPart.allCases.enumerated() {
            let hours = detail.hours.filter { $0.hour / 6 == index && $0.count > 0 }
            let count = hours.reduce(0) { $0 + $1.count }
            let mean = count > 0 ? hours.reduce(0) { $0 + $1.averageMgDl * Double($1.count) } / Double(count) : nil
            let x = left + Double(index) * half / 4
            canvas.text(String(format: "%@ %02d–%02d", name(of: part), index * 6, index * 6 + 6), x, y, 7.6, .regular, .secondary, fit: half / 4 - 4)
            canvas.text(mean.map(glucose) ?? "–", x, y + 10, 12, .bold)
        }
        if analytics.insights.mealRises.isEmpty {
            canvas.text(say("Fewer than 3 logged meals at each time.", "Записано менше ніж 3 прийоми їжі в кожну пору."), second, y + 2, 8, .regular, .secondary, fit: half)
        }
        for (index, rise) in analytics.insights.mealRises.enumerated() {
            let x = second + Double(index) * half / 3
            canvas.text(name(of: rise.meal) + ", " + say("\(rise.meals) times", plural(rise.meals, "раз", "рази", "разів")), x, y, 7.6, .regular, .secondary, fit: half / 3 - 4)
            canvas.text("+" + glucose(rise.averageRiseMgDl), x, y + 10, 12, .bold)
        }
        return y + 36
    }

    private mutating func hoursPastLimits(_ top: Double) -> Double {
        heading(say("When glucose left the range", "О котрій годині глюкоза виходила за межі"), top,
                say("height: on how many of \(dayCount) days", "висота: у скільки днів із \(dayCount)"))
        let y = top + 20, available = 150.0
        let hours = detail.hourDays
        let highest = max(1, hours.map { $0.high + $0.veryHigh }.max() ?? 1), lowest = max(1, hours.map { $0.low + $0.veryLow }.max() ?? 1)
        // The words need a line of room even when nothing was low or high.
        let unit = min((available - 24) / Double(highest + lowest), 12)
        let upper = max(12, unit * Double(highest)) + 6, zero = y + upper
        let chartX = left + 26, chartWidth = width - 26, hourWidth = chartWidth / 24
        let step = [1, 2, 5, 10, 20, 50, 100].first { Double($0) * unit >= 22 } ?? 200
        for count in stride(from: step, through: max(highest, step), by: step) where Double(count) * unit <= upper {
            canvas.line(chartX, zero - Double(count) * unit, right, zero - Double(count) * unit)
            canvas.text("\(count)", chartX - 4, zero - Double(count) * unit - 4.3, 7.2, .regular, .secondary, align: .right)
        }
        for count in stride(from: step, through: lowest, by: step) {
            canvas.line(chartX, zero + Double(count) * unit, right, zero + Double(count) * unit)
            canvas.text("\(count)", chartX - 4, zero + Double(count) * unit - 4.3, 7.2, .regular, .secondary, align: .right)
        }
        canvas.text("0", chartX - 4, zero - 4.3, 7.2, .regular, .secondary, align: .right)
        canvas.line(chartX, zero, right, zero, .text, 0.9)
        let lower = zero + max(12, unit * Double(lowest)) + 6
        for (hour, item) in hours.enumerated() {
            let x = chartX + Double(hour) * hourWidth + 1.6, barWidth = hourWidth - 3.2
            canvas.share(x, zero - Double(item.high) * unit, barWidth, Double(item.high) * unit, .high)
            canvas.share(x, zero - Double(item.high + item.veryHigh) * unit, barWidth, Double(item.veryHigh) * unit, .veryHigh)
            canvas.share(x, zero, barWidth, Double(item.low) * unit, .low)
            canvas.share(x, zero + Double(item.low) * unit, barWidth, Double(item.veryLow) * unit, .veryLow)
        }
        for hour in stride(from: 0, through: 24, by: 3) {
            canvas.text(clock(hour), chartX + Double(hour) * hourWidth, lower + 1, 7.2, .regular, .secondary, align: hour == 24 ? .right : .center)
        }
        // Each side is named over the hour where its bars leave the most room.
        func quietest(_ value: (GlucoseReportHourDays) -> Int) -> Double {
            let starts = Array(0...(max(4, hours.count) - 4))
            let best = starts.min { first, second in
                hours[first..<first + 4].map(value).max() ?? 0 < hours[second..<second + 4].map(value).max() ?? 0
            }
            return chartX + Double(best ?? 0) * hourWidth + 3
        }
        if hours.count == 24 {
            canvas.text(above(Limits.timeInRangeHighMgDl), quietest { $0.high + $0.veryHigh }, zero - upper, 7.6, .semibold, .secondary)
            canvas.text(below(Limits.timeInRangeLowMgDl), quietest { $0.low + $0.veryLow }, zero + 2, 7.6, .semibold, .secondary)
        }
        return lower + 18
    }

    private mutating func episodes(_ top: Double) -> Double {
        let table = 250.0, second = left + table + 20, secondWidth = width - table - 20
        let lows = analytics.episodes.filter { $0.kind == .low }
        let listed = Array(lows.suffix(7))
        canvas.text(say("Episodes of 15 minutes or more", "Епізоди від 15 хвилин"), left, top, 11.5, .bold, .title)
        canvas.text(lows.count > listed.count ? say("The latest \(listed.count) of \(lows.count) lows", "Останні \(listed.count) низьких із \(lows.count)")
                        : say("Every low", "Кожна низька"), second, top, 11.5, .bold, .title)
        let y = top + 18
        let low = analytics.lowEpisodes, high = analytics.highEpisodes
        func value(_ summary: GlucoseReportEpisodeSummary, _ text: String) -> String { summary.count > 0 ? text : "–" }
        func block(_ summary: GlucoseReportEpisodeSummary) -> String {
            value(summary, "\(clock(summary.busiestBlockStartHour))–\(clock(summary.busiestBlockStartHour + GlucoseReportEpisodes.blockHours))")
        }
        let rows: [(String, String, String)] = [
            ("", say("Lows", "Низькі"), say("Highs", "Високі")),
            (say("In total", "Усього"), "\(low.count)", "\(high.count)"),
            (say("Per day", "За добу"), number(low.perDay), number(high.perDay)),
            (say("Typical length", "Типова тривалість"), value(low, duration(low.medianDurationMinutes)), value(high, duration(high.medianDurationMinutes))),
            (say("Longest", "Найдовший"), value(low, duration(low.longestDurationMinutes)), value(high, duration(high.longestDurationMinutes))),
            (say("All together", "Разом"), value(low, duration(low.totalMinutes)), value(high, duration(high.totalMinutes))),
            (capitalized(below(Limits.veryLowMgDl)) + " / " + above(Limits.veryHighMgDl), "\(low.severeCount)", "\(high.severeCount)"),
            (say("Most often", "Найчастіше"), block(low), block(high))
        ]
        for (index, row) in rows.enumerated() {
            let rowY = y + Double(index) * 14
            canvas.text(row.0, left, rowY + 2, 8.2, .regular, .secondary, fit: 108)
            canvas.text(row.1, left + 176, rowY + 2, index == 0 ? 8 : 8.6, .semibold, index == 0 ? .secondary : .text, align: .right, fit: 66)
            canvas.text(row.2, left + table, rowY + 2, index == 0 ? 8 : 8.6, .semibold, index == 0 ? .secondary : .text, align: .right, fit: 70)
            canvas.line(left, rowY + 13.5, left + table, rowY + 13.5, .rule, index == 0 ? 0.8 : 0.35)
        }

        if listed.isEmpty {
            canvas.text(say("There were no lows of 15 minutes or more.", "Низьких від 15 хвилин не було."), second, y + 2, 8.6, .regular, .secondary, fit: secondWidth)
        } else {
            let titles = [say("Day", "День"), say("Start", "Початок"), say("Length", "Тривала"), say("Lowest", "Найнижча")]
            let edges = [0, 126, 196, secondWidth]
            for index in 0...listed.count {
                let episode = index == 0 ? nil : listed[index - 1]
                let cells = episode.map {
                    [shortWeekday($0.start) + ", " + dayAndMonth($0.start), clock(minutes: minuteOfDay($0.start)), duration($0.durationMinutes), glucose($0.extremeMgDl)]
                } ?? titles
                let rowY = y + Double(index) * 14
                for (column, cell) in cells.enumerated() {
                    canvas.text(cell, second + edges[column], rowY + 2, index == 0 ? 8 : 8.6, index == 0 || column == 3 ? .semibold : .regular,
                                index == 0 ? .secondary : .text, align: column == 0 ? .left : .right, fit: column == 0 ? 92 : 62)
                }
                canvas.line(second, rowY + 13.5, second + secondWidth, rowY + 13.5, .rule, index == 0 ? 0.8 : 0.35)
            }
        }
        return y + 8 * 14 + 14
    }

    private mutating func weekdays(_ top: Double) -> Double {
        heading(say("Days of the week", "Дні тижня"), top)
        var y = top + 18
        let edges = [318.0, 372, 426, 480, width]
        let titles = [say("Average", "Середня"), configuration.text(.inRange), configuration.text(.low), configuration.text(.high), say("Days", "Днів")]
        for (edge, title) in zip(edges, titles) {
            canvas.text(title, left + edge, y, 7.8, .semibold, .secondary, align: .right, fit: 50)
        }
        y += 11
        for day in analytics.weekdays {
            canvas.text(GlucoseReportFormatting.weekdayName(day.weekday, language: language), left, y + 1, 8.6, .semibold, fit: 74)
            canvas.shares(day.ranges, left + 80, y + 2, 186, 7.5)
            let shares = day.ranges.wholeShares
            let cells = day.readingCount > 0 ? [glucose(day.averageMgDl), "\(shares[1])%", "\(shares[0])%", "\(shares[2])%", "\(day.dayCount)"] : ["–", "–", "–", "–", "0"]
            for (index, cell) in cells.enumerated() {
                canvas.text(cell, left + edges[index], y + 1, 8.6, index == 1 ? .bold : .regular, align: .right)
            }
            y += 15.5
        }
        return y
    }

    // MARK: Every day

    private mutating func dayChartsPage(_ range: Range<Int>) -> Double {
        let note = detail.daysWithReadings > detail.dayCharts.count
            ? say("The latest \(detail.dayCharts.count) of \(detail.daysWithReadings) days with readings. A row is a week, a column a day of the week.",
                  "Останні \(detail.dayCharts.count) із \(detail.daysWithReadings) днів із показниками. Рядок: тиждень, стовпчик: день тижня.")
            : say("A row is a week, a column a day of the week.", "Рядок: тиждень, стовпчик: день тижня.")
        header(say("Every day", "Кожен день"), note)
        let gap = 8.0, cell = (width - 6 * gap) / 7
        var y = 70.0
        for (index, weekday) in weekdaysInOrder.enumerated() {
            canvas.text(GlucoseReportFormatting.weekdayName(weekday, language: language), left + Double(index) * (cell + gap), y, 8, .semibold, .secondary, fit: cell)
        }
        y += 14
        // One scale on all pages, so that any two days can be compared.
        let ceiling = self.ceiling(of: detail.dayCharts)
        let charts = Array(detail.dayCharts[range])
        for week in GlucoseReportDetail.weekRanges(of: charts.map(\.date), calendar: calendar) {
            canvas.line(left, y, right, y)
            for (index, chart) in charts[week].enumerated() {
                let x = left + Double(column(of: chart.date)) * (cell + gap), chartY = y + 5
                let isNamed = index == 0 || calendar.component(.day, from: chart.date) == 1
                canvas.text(isNamed ? text(chart.date, template: "dMMM") : dayNumber(chart.date), x, chartY, 8.4, .bold, fit: cell - 26)
                let shares = wholeShares(of: chart.date) ?? [0, 0, 0]
                canvas.text("\(shares[1])%", x + cell, chartY, 8.4, .bold, align: .right)
                dayChart(chart.segments, x: x, y: chartY + 13, width: cell, height: 64, top: ceiling, lineWidth: 0.9, hatching: 2.4)
                canvas.text("Ø " + glucose(chart.averageMgDl), x, chartY + 80, 7.6, .regular, .secondary)
                if shares[0] > 0 {
                    canvas.text(configuration.text(.low).lowercased(with: language.locale) + " \(shares[0])%", x + cell, chartY + 80, 7.6, .semibold, .low, align: .right, fit: cell - 26)
                }
            }
            y += 111
        }
        canvas.text(say("Bold on the right: time in range. Vertical lines: 06:00, 12:00, 18:00. A break in the line: the sensor sent no data.",
                        "Жирним праворуч: час у діапазоні. Вертикальні лінії: 06:00, 12:00, 18:00. Розрив лінії: сенсор не передавав даних."),
                    left, y + 4, 7.6, .regular, .secondary, fit: width)
        return y + 14
    }

    // MARK: Hours of the day and limits

    private mutating func hourlyTablesPage() -> Double {
        header(say("Glucose by hour of the day", "Глюкоза за годинами доби"),
               say("Bar: light 5–95%, dark 25–75%, line: median. Vertical lines: ", "Смуга: світла 5–95%, темна 25–75%, риска: медіана. Вертикальні лінії: ")
                   + "\(glucose(Limits.timeInRangeLowMgDl)), \(glucose(Limits.timeInRangeHighMgDl)).")
        var y = 70.0
        let edges = [86.0, 312, 366, 422, 474, width - 2]
        let titles = [say("Readings", "Показн."), say("Median", "Медіана"), "25–75%", "10–90%", "5–95%", configuration.text(.inRange)]
        canvas.text(say("Hour", "Година"), left, y, 7.8, .semibold, .secondary)
        for (edge, title) in zip(edges, titles) {
            canvas.text(title, left + edge, y, 7.8, .semibold, .secondary, align: .right, fit: 50)
        }
        y += 13

        let barX = left + 100, barWidth = 172.0
        let top = min(450, max(310, (detail.hours.map(\.p95MgDl).max() ?? 0)))
        func x(_ mgDl: Double) -> Double { barX + barWidth * (min(max(mgDl, 40), top) - 40) / (top - 40) }
        let low = x(Limits.timeInRangeLowMgDl), high = x(Limits.timeInRangeHighMgDl)
        var hasMissedHour = false
        for hour in detail.hours {
            let rowY = y + Double(hour.hour) * 18.5 + Double(hour.hour / 6) * 6
            let isFirst = hour.hour % 6 == 0
            canvas.line(left, rowY - (isFirst ? 2.5 : 0.6), right, rowY - (isFirst ? 2.5 : 0.6), isFirst ? .title : .rule, isFirst ? 0.7 : 0.3)
            canvas.text(clock(hour.hour), left, rowY + 2, 8.6, .semibold)
            canvas.text("\(hour.count)", left + edges[0], rowY + 2, 8, .regular, .secondary, align: .right)
            canvas.rect(low, rowY, high - low, 15, .targetBand)
            guard hour.count > 0 else {
                canvas.text(say("no data", "немає даних"), left + edges[1], rowY + 2, 8, .regular, .secondary, align: .right)
                continue
            }
            canvas.rect(x(hour.p5MgDl), rowY + 4, x(hour.p95MgDl) - x(hour.p5MgDl), 7, GlucoseReportInk(0xC4CCD4))
            canvas.rect(x(hour.p25MgDl), rowY + 2.5, x(hour.p75MgDl) - x(hour.p25MgDl), 10, .bar)
            if hour.p5MgDl < Limits.timeInRangeLowMgDl {
                canvas.rect(x(hour.p5MgDl), rowY + 4, min(low, x(hour.p95MgDl)) - x(hour.p5MgDl), 7, .low)
            }
            canvas.rect(x(hour.medianMgDl) - 1, rowY + 1, 2, 13, .text)
            canvas.line(low, rowY, low, rowY + 15, .text, 0.6)
            canvas.line(high, rowY, high, rowY + 15, .text, 0.6)

            func span(_ from: Double, _ to: Double) -> String { "\(glucose(from))–\(glucose(to))" }
            canvas.text(glucose(hour.medianMgDl), left + edges[1], rowY + 1.6, 9, .bold, align: .right)
            canvas.text(span(hour.p25MgDl, hour.p75MgDl), left + edges[2], rowY + 2, 8, align: .right)
            canvas.text(span(hour.p10MgDl, hour.p90MgDl), left + edges[3], rowY + 2, 8, align: .right)
            canvas.text(span(hour.p5MgDl, hour.p95MgDl), left + edges[4], rowY + 2, 8, align: .right)
            let inRange = Int(hour.inRangePercentage.rounded())
            let isMissed = inRange < Int(Limits.dailyTimeInRangeTargetPercentage)
            canvas.text("\(inRange)%", left + edges[5], rowY + 1.6, 9, isMissed ? .bold : .regular, align: .right)
            if isMissed {
                canvas.verdict(false, left + edges[5] - 34, rowY + 2)
                hasMissedHour = true
            }
        }
        y += 24 * 18.5 + 22
        if hasMissedHour {
            canvas.text(say("Triangle: less than 70% of the readings of that hour are in range.", "Трикутник: о цій годині менше ніж 70% показників у діапазоні."),
                        left, y, 7.6, .regular, .secondary)
        }
        return limitsTable(y + 24)
    }

    private mutating func limitsTable(_ top: Double) -> Double {
        heading(say("How much and how long past the limits", "Скільки й як довго за межами"), top,
                say("episodes of 15 minutes or more; a return of up to 15 minutes does not end one", "епізоди від 15 хвилин; повернення до 15 хвилин епізод не перериває"))
        var y = top + 20
        let edges = [190.0, 280, 390, width]
        canvas.text(say("Limit", "Межа"), left, y, 7.8, .semibold, .secondary)
        let titles = [say("Episodes", "Епізодів"), say("Per day", "За добу"), say("Hours per day", "Годин на добу"), say("Average length", "Середня тривалість")]
        for (edge, title) in zip(edges, titles) { canvas.text(title, left + edge, y, 7.8, .semibold, .secondary, align: .right) }
        y += 12
        let bands: [Double: GlucoseReportBand] = [Limits.veryLowMgDl: .veryLow, Limits.timeInRangeLowMgDl: .low, Limits.timeInRangeHighMgDl: .high, Limits.veryHighMgDl: .veryHigh]
        for row in detail.thresholds.reversed() {
            canvas.line(left, y, right, y)
            canvas.share(left, y + 4, 14, 9, bands[row.limitMgDl] ?? .inRange, spacing: 2.6)
            canvas.text(row.isLow ? below(row.limitMgDl) : above(row.limitMgDl), left + 20, y + 3.5, 9.4, .semibold)
            // One low can fall below 54 mg/dL more than once; the summary of episodes counts such lows, this table the falls.
            var count = "\(row.episodes)"
            let severe = analytics.lowEpisodes.severeCount
            if row.limitMgDl == Limits.veryLowMgDl, row.episodes != severe {
                let isOften = row.episodes > severe
                count += isOften ? say(", in \(severe) lows", severe == 1 ? ", в одній низькій" : ", у \(severe) низьких")
                    : say(", with short ones in \(severe) lows", severe == 1 ? ", з короткими в одній низькій" : ", з короткими у \(severe) низьких")
            }
            let cells = [count, number(row.perDay, 2), number(row.hoursPerDay, 2), row.episodes > 0 ? duration(row.averageMinutes) : "–"]
            for (edge, cell) in zip(edges, cells) { canvas.text(cell, left + edge, y + 3.5, 9.4, align: .right, fit: 110) }
            y += 17
        }
        return y
    }

    // MARK: Daily log

    private mutating func dayLogPage(_ range: Range<Int>) -> Double {
        header(say("Daily log", "Журнал за днями"), say("A total for each week, and for the whole period at the end.", "Підсумок кожного тижня, а в кінці всього періоду."))
        let edges = [112.0, 168, 0, 356, 396, 436, 482, width - 2]
        let titles = [say("Average", "Середня"), say("Min–max", "Мін–макс"), "", configuration.text(.inRange), configuration.text(.low), configuration.text(.high),
                      say("Measured", "Повнота"), say("Readings", "Показн.")]
        canvas.text(say("Date", "Дата"), left, 70, 7.8, .semibold, .secondary)
        for (edge, title) in zip(edges, titles) { canvas.text(title, left + edge, 70, 7.8, .semibold, .secondary, align: .right, fit: 46) }
        canvas.line(left, 82, right, 82, .title, 0.9)

        let shown = Array(days[range])
        let weeks = GlucoseReportDetail.weekRanges(of: days.map(\.date), calendar: calendar)
        let ending = weeks.filter { range.contains($0.upperBound - 1) }
        let isLast = range.upperBound == days.count
        let room = Self.contentLimit - 83 - 16 - Double(ending.count) * 21 - (isLast ? 19 : 0)
        let rowHeight = min(16.5, room / Double(max(shown.count, 1)))
        var y = 83.0

        func row(_ name: String, _ group: Group, measured: Double, height: Double, fill: GlucoseReportInk?) {
            let isTotal = fill != nil
            if let fill { canvas.rect(left, y, width, height, fill) }
            let size = min(8.8, height - 4), textY = y + (height - size * 1.25) / 2
            let shares = group.ranges.wholeShares
            canvas.text(name, left + (isTotal ? 3 : 0), textY, size, isTotal ? .semibold : .regular, fit: 84)
            canvas.text(glucose(group.averageMgDl), left + edges[0], textY, size, isTotal ? .bold : .regular, align: .right)
            canvas.text("\(glucose(group.days.map(\.minimumMgDl).min() ?? 0))–\(glucose(group.days.map(\.maximumMgDl).max() ?? 0))", left + edges[1], textY, size, align: .right, fit: 54)
            canvas.shares(group.ranges, left + 184, textY + 1.5, 132, size - 1)
            canvas.text("\(shares[1])%", left + edges[3], textY, size, .bold, align: .right)
            canvas.text("\(shares[0])%", left + edges[4], textY, size, shares[0] >= 4 ? .bold : .regular, align: .right)
            canvas.text("\(shares[2])%", left + edges[5], textY, size, shares[2] >= 25 ? .bold : .regular, align: .right)
            canvas.text(percent(measured), left + edges[6], textY, size, measured < Limits.minimumDataCapturePercentage ? .bold : .regular, align: .right)
            canvas.text("\(group.count)", left + edges[7], textY, size, align: .right)
            y += height
            if !isTotal { canvas.line(left, y, right, y, .rule, 0.35) }
        }

        for index in range {
            let day = days[index]
            row(shortWeekday(day.date) + ", " + dayAndMonth(day.date), Group(days: [day]),
                measured: GlucoseReportDetail.coveragePercentage(of: day, periodEnd: analytics.periodEnd, calendar: calendar), height: rowHeight, fill: nil)
            if let week = weeks.first(where: { $0.upperBound - 1 == index }) {
                // The whole week, also the days that stand on the page before.
                let weekStart = GlucoseReportDetail.weekStart(of: day.date, calendar: calendar)
                let all = analytics.dailySummaries.filter { GlucoseReportDetail.weekStart(of: $0.date, calendar: calendar) == weekStart }
                row(shortInterval(all.first?.date ?? day.date, all.last?.date ?? day.date), Group(days: Array(days[week])), measured: coverage(of: all), height: 16, fill: .panel)
                y += 5
            }
        }
        if isLast, !days.isEmpty {
            row(say("Whole period", "Увесь період"), Group(days: days), measured: analytics.dataCapturePercentage, height: 19, fill: .strongPanel)
        }
        canvas.text(say("Bold in Low and High: the target is missed (below \(glucose(Limits.timeInRangeLowMgDl)) under 4%, above \(glucose(Limits.timeInRangeHighMgDl)) under 25%).",
                        "Жирним у «Низько» та «Високо»: поза ціллю (нижче \(glucose(Limits.timeInRangeLowMgDl)) до 4%, вище \(glucose(Limits.timeInRangeHighMgDl)) до 25%)."),
                    left, y + 5, 7.6, .regular, .secondary, fit: width)
        return y + 15
    }

    /// "18–20 December", without the year.
    private func shortInterval(_ first: Date, _ last: Date) -> String {
        if first == last { return dayAndMonth(first) }
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            let whole = dayAndMonth(last), day = dayNumber(last)
            // The day stands first in some languages and last in others.
            guard let place = whole.range(of: day) else { return whole }
            return whole.replacingCharacters(in: place, with: "\(dayNumber(first))–\(day)")
        }
        return text(first, template: "dMMM") + " – " + text(last, template: "dMMM")
    }

    private func coverage(of days: [GlucoseReportDailySummary]) -> Double {
        let minutes = days.reduce(0.0) { sum, day in
            let next = calendar.date(byAdding: .day, value: 1, to: day.date) ?? day.date
            return sum + max(0, min(next, analytics.periodEnd).timeIntervalSince(day.date)) / 60
        }
        return minutes > 0 ? min(100, Double(days.reduce(0) { $0 + $1.measuredMinutes }) / minutes * 100) : 0
    }

    // MARK: Closed loop

    private mutating func insulinDeliveryPage() -> Double {
        guard let loop = analytics.aidAnalytics else { return 60 }
        let chartDays = interval(loop.loopalyzerStartDate, loop.loopalyzerEndDate.addingTimeInterval(-1))
        header(say("The closed loop at work", "Робота петлі"),
               say("Tiles: all \(dayCount) days. Charts: the average of \(chartDays) on one time axis.",
                   "Плитки: за всі \(dayCount) днів. Графіки: середнє за \(chartDays), вісь часу спільна."))
        var y = loopTiles(loop, 70)
        let points = loop.loopalyzerPoints.sorted { $0.minuteOfDay < $1.minuteOfDay }
        y = loopGlucose(points, y)
        if loop.supportsScheduledBasalAnalytics { y = loopBasal(points, y) }
        y = loopInsulin(loop, points, y)
        y = loopCarbs(loop, points, y)
        for hour in stride(from: 0, through: 24, by: 3) {
            canvas.text(clock(hour), loopAxis(Double(hour * 60)), y - 6, 7.2, .regular, .secondary, align: hour == 24 ? .right : .center)
        }
        y += 14
        for profile in loop.profileSchedules.suffix(1) { y = loopProfile(profile, y) }
        return y
    }

    private func loopAxis(_ minute: Double) -> Double { left + 26 + (width - 26) * minute / 1440 }

    private mutating func loopTiles(_ loop: GlucoseReportAIDAnalytics, _ y: Double) -> Double {
        let tiles = [
            (say("System", "Система"), loop.systemDescription),
            (configuration.text(.pump), loop.pumpDescription ?? "–"),
            (say("Loop was running", "Петля працювала"), percent(loop.loopingTimePercentage) + say(" of the time", " часу")),
            (say("Insulin per day, average", "Добова доза, середня"), loop.averageTDD.map { number($0) + " " + insulinUnit } ?? "–")
        ]
        let tile = (width - 24) / 4
        for (index, item) in tiles.enumerated() {
            let x = left + Double(index) * (tile + 8)
            canvas.rect(x, y, tile, 33, .panel, radius: 4)
            canvas.text(item.0, x + 8, y + 5, 7.8, .regular, .secondary, fit: tile - 16)
            canvas.text(item.1, x + 8, y + 16, 10.5, .bold, fit: tile - 16)
        }
        return y + 46
    }

    private mutating func loopGlucose(_ points: [GlucoseReportLoopalyzerPoint], _ top: Double) -> Double {
        canvas.text(say("Glucose, ", "Глюкоза, ") + glucoseUnit, left, top, 9.4, .bold, .title)
        var segments: [[GlucoseReportDayChart.Point]] = []
        for point in points {
            guard let value = point.glucoseMgDl else { continue }
            let next = GlucoseReportDayChart.Point(minuteOfDay: Int(point.bucketMidpointMinute), mgDl: value)
            if let last = segments.last?.last, next.minuteOfDay - last.minuteOfDay <= 30 {
                segments[segments.count - 1].append(next)
            } else {
                segments.append([next])
            }
        }
        let highest = segments.joined().map(\.mgDl).max() ?? 0
        let axes = dayChart(segments, x: left + 26, y: top + 14, width: width - 26, height: 86, top: min(450, max(210, (highest / 10).rounded(.up) * 10 + 10)),
                            hours: Array(stride(from: 0, through: 24, by: 3)), lineWidth: 1.8)
        for limit in [Limits.timeInRangeLowMgDl, Limits.timeInRangeHighMgDl] {
            canvas.text(glucose(limit), left + 22, axes.y(limit) - 4.3, 7.2, .bold, align: .right)
        }
        return top + 109
    }

    /// Frame of one loop chart; gives back the scale.
    private mutating func loopFrame(_ title: String, _ top: Double, height: Double, highest: Double, lowest: Double = 0, ticks: [Double], fit: Double = 180) -> (Double) -> Double {
        canvas.text(title, left, top, 9.4, .bold, .title, fit: fit)
        let y = top + 14
        let scale: (Double) -> Double = { y + height * (1 - (min(max($0, lowest), highest) - lowest) / (highest - lowest)) }
        for hour in stride(from: 0, through: 24, by: 3) {
            canvas.line(loopAxis(Double(hour * 60)), y, loopAxis(Double(hour * 60)), y + height, .rule, hour % 6 == 0 ? 0.5 : 0.25)
        }
        for tick in ticks {
            canvas.line(left + 26, scale(tick), right, scale(tick))
            canvas.text(number(tick, tick == tick.rounded() ? 0 : 1), left + 22, scale(tick) - 4.3, 7.2, .regular, .secondary, align: .right)
        }
        return scale
    }

    private mutating func loopBasal(_ points: [GlucoseReportLoopalyzerPoint], _ top: Double) -> Double {
        let delivered = points.map { point in point.scheduledBasalRate.flatMap { rate in point.basalDeltaRate.map { max(0, rate + $0) } } }
        let highest = max(0.5, (delivered.compactMap { $0 } + points.compactMap(\.scheduledBasalRate)).max() ?? 1)
        let ceiling = (highest * 2).rounded(.up) / 2
        let step = ceiling <= 1 ? 0.5 : ceiling <= 3 ? 1 : (ceiling / 3).rounded(.up)
        let scale = loopFrame(say("Basal, U/h", "Базал, Од/год"), top, height: 74, highest: ceiling, ticks: Array(stride(from: 0, through: ceiling, by: step)), fit: 110)
        canvas.rect(left + 150, top + 2, 11, 7, .insulin)
        canvas.text(say("delivered by the loop", "введено петлею"), left + 165, top + 1.5, 7.6, .regular, .secondary)
        canvas.line(left + 262, top + 5.5, left + 273, top + 5.5, .text, 1.3)
        canvas.text(say("scheduled in the profile", "заплановано в профілі"), left + 277, top + 1.5, 7.6, .regular, .secondary)
        for (point, rate) in zip(points, delivered) {
            guard let rate else { continue }
            let x = loopAxis(point.bucketStartMinute), barWidth = loopAxis(point.bucketEndMinute) - x
            canvas.rect(x + 0.4, scale(rate), barWidth - 0.8, scale(0) - scale(rate), .insulin)
        }
        var steps: [CGPoint] = []
        var end = -1.0
        for point in points {
            guard let rate = point.scheduledBasalRate else { continue }
            if point.bucketStartMinute > end {
                canvas.polyline(steps, .text, 1.3)
                steps = []
            }
            steps.append(CGPoint(x: loopAxis(point.bucketStartMinute), y: scale(rate)))
            steps.append(CGPoint(x: loopAxis(point.bucketEndMinute), y: scale(rate)))
            end = point.bucketEndMinute
        }
        canvas.polyline(steps, .text, 1.3)
        return top + 97
    }

    private mutating func loopArea(_ values: [(minute: Double, value: Double)], _ scale: (Double) -> Double, _ ink: GlucoseReportInk) {
        var run: [(minute: Double, value: Double)] = []
        func close() -> [CGPoint] {
            guard let first = run.first, let last = run.last else { return [] }
            return [CGPoint(x: loopAxis(first.minute), y: scale(0))] + run.map { CGPoint(x: loopAxis($0.minute), y: scale($0.value)) }
                + [CGPoint(x: loopAxis(last.minute), y: scale(0))]
        }
        for item in values {
            if let last = run.last, item.minute - last.minute > 30 {
                canvas.polygon(close(), ink)
                run = []
            }
            // The first and the last quarter of an hour reach the edges of the day.
            if run.isEmpty, item.minute < 15 { run.append((0, item.value)) }
            run.append(item)
            if item.minute > 1425 { run.append((1440, item.value)) }
        }
        canvas.polygon(close(), ink)
    }

    /// Bars for single entries, and the average of entries that stand close together.
    private mutating func loopEntries(_ markers: [GlucoseReportLoopalyzerTreatmentMarker], _ scale: (Double) -> Double, unit: String, places: Int, least: Double) {
        for marker in markers {
            let x = loopAxis(Double(marker.minuteOfDay))
            canvas.rect(x - 1, scale(marker.amount), 2, scale(0) - scale(marker.amount), .text)
        }
        var clusters: [[GlucoseReportLoopalyzerTreatmentMarker]] = []
        for marker in markers.filter({ $0.amount >= least }).sorted(by: { $0.minuteOfDay < $1.minuteOfDay }) {
            if let last = clusters.last?.last, marker.minuteOfDay - last.minuteOfDay <= 60 {
                clusters[clusters.count - 1].append(marker)
            } else {
                clusters.append([marker])
            }
        }
        var free = -Double.infinity
        for cluster in clusters {
            let mean = cluster.reduce(0) { $0 + $1.amount } / Double(cluster.count)
            let middle = Double(cluster.reduce(0) { $0 + $1.minuteOfDay }) / Double(cluster.count)
            let label = (cluster.count > 1 ? "≈ " : "") + number(mean, places) + " " + unit
            let half = canvas.measure(label, 7.6, .semibold) / 2
            let x = min(max(loopAxis(middle), left + 26 + half), right - half)
            guard x - half > free else { continue }
            canvas.text(label, x, scale(cluster.map(\.amount).max() ?? 0) - 10, 7.6, .semibold, align: .center)
            free = x + half + 4
        }
    }

    private mutating func loopKey(_ text: String, _ top: Double) {
        canvas.rect(left + 192, top + 1, 2, 9, .text)
        canvas.text(text, left + 203, top + 1.5, 7.6, .regular, .secondary)
    }

    private mutating func loopInsulin(_ loop: GlucoseReportAIDAnalytics, _ points: [GlucoseReportLoopalyzerPoint], _ top: Double) -> Double {
        let values = points.compactMap { point in point.iob.map { (minute: point.bucketMidpointMinute, value: $0) } }
        let entries = loop.insulinTreatmentMarkers
        let largest = entries.map(\.amount).max() ?? 0
        let highest = max(1, ((values.map(\.value).max() ?? 0) * 1.05).rounded(.up), (largest * 1.15).rounded(.up))
        // Insulin on board is below zero while the loop has held back more basal than is scheduled.
        let lowest = min(0, (values.map(\.value).min() ?? 0).rounded(.down))
        let scale = loopFrame(say("Insulin on board (IOB), U", "Активний інсулін (IOB), Од"), top, height: 66, highest: highest, lowest: lowest,
                              ticks: lowest < 0 ? [lowest, 0, highest] : [0, highest])
        // Microboluses arrive as ordinary boluses, so the many short marks on the zero line are named by their size.
        loopKey(entries.contains { $0.amount < 1 }
                    ? say("boluses of these three days; the short marks are small and automatic doses",
                          "болюси цих трьох днів; дрібні позначки: малі й автоматичні дози")
                    : say("boluses of these three days", "болюси цих трьох днів"), top)
        loopArea(values, scale, .insulin)
        loopEntries(entries, scale, unit: insulinUnit, places: 1, least: max(1, largest * 0.3))
        return top + 89
    }

    private mutating func loopCarbs(_ loop: GlucoseReportAIDAnalytics, _ points: [GlucoseReportLoopalyzerPoint], _ top: Double) -> Double {
        let values = loop.supportsCOB ? points.compactMap { point in point.cob.map { (minute: point.bucketMidpointMinute, value: $0) } } : []
        let entries = loop.carbTreatmentMarkers
        let largest = entries.map(\.amount).max() ?? 0
        let highest = max(10, (max((values.map(\.value).max() ?? 0) * 1.05, largest * 1.15) / 10).rounded(.up) * 10)
        let title = loop.supportsCOB ? say("Carbs on board (COB), g", "Активні вуглеводи (COB), г") : say("Logged carbs, g", "Записані вуглеводи, г")
        let scale = loopFrame(title, top, height: 66, highest: highest, ticks: [0, highest])
        loopKey(loop.supportsCOB ? say("meals of these three days", "їжа цих трьох днів") : configuration.text(.careLinkCarbChartTitle), top)
        loopArea(values, scale, .carbs)
        loopEntries(entries, scale, unit: gramUnit, places: 0, least: max(5, largest * 0.2))
        return top + 89
    }

    private mutating func loopProfile(_ profile: GlucoseReportAIDProfileSchedule, _ top: Double) -> Double {
        struct Row {
            let start: Int
            var end: Int
            let value: Double
        }
        /// Neighbouring stretches with the same value are one row.
        func rows(_ values: [GlucoseReportAIDProfileSchedule.ScheduleValue]) -> [Row] {
            let sorted = values.sorted { $0.secondsFromMidnight < $1.secondsFromMidnight }
            var rows: [Row] = []
            for (index, item) in sorted.enumerated() {
                let end = index + 1 < sorted.count ? sorted[index + 1].secondsFromMidnight / 60 : 1440
                if let last = rows.last, last.value == item.value {
                    rows[rows.count - 1].end = end
                } else {
                    rows.append(Row(start: item.secondsFromMidnight / 60, end: end, value: item.value))
                }
            }
            return rows
        }
        func cells(_ rows: [Row], _ text: (Double) -> String) -> [(hours: String, value: String)] {
            rows.map { ("\(clock(minutes: $0.start))–\(clock(minutes: $0.end))", text($0.value)) }
        }

        heading(say("Profile ", "Профіль ") + "«\(profile.name)»", top,
                say("in use since ", "діє з ") + GlucoseReportFormatting.dateTime(profile.startDate, language: language))
        let basal = rows(profile.basal)
        let daily = basal.reduce(0) { $0 + $1.value * Double($1.end - $1.start) / 60 }
        let columns = [
            (say("Basal, U/h", "Базал, Од/год"), cells(basal) { number($0, 2) }, say("\(number(daily)) U a day in total", "разом \(number(daily)) Од на добу")),
            (say("Carb ratio, g/U", "Вуглеводний коефіцієнт, г/Од"), cells(rows(profile.carbRatio)) { number($0, $0 == $0.rounded() ? 0 : 1) }, ""),
            (say("Sensitivity, \(glucoseUnit) per U", "Чутливість, \(glucoseUnit) на 1 Од"), cells(rows(profile.sensitivity)) { glucose($0) }, "")
        ]
        let y = top + 19
        // A profile of up to 24 stretches fits under each other, a longer one stands in two columns.
        let split = (columns.map(\.1.count).max() ?? 0) > 24
        let most = columns.map { split ? ($0.1.count + 1) / 2 : $0.1.count }.max() ?? 0
        let rowHeight = min(12.2, (Self.contentLimit - y - 30) / Double(max(most, 1)))
        let size = min(8.2, rowHeight - 1.4)
        let column = (width - 20) / 3
        for (index, item) in columns.enumerated() {
            let x = left + Double(index) * (column + 10)
            canvas.text(item.0, x, y, 8.2, .semibold, fit: column)
            canvas.line(x, y + 12, x + column, y + 12, .text, 0.7)
            let isSplit = split && item.1.count > most
            let cell = isSplit ? (column - 10) / 2 : column
            for (rowIndex, row) in item.1.enumerated() {
                let rowX = x + (isSplit && rowIndex >= most ? cell + 10 : 0), rowY = y + 15 + Double(isSplit ? rowIndex % most : rowIndex) * rowHeight
                let value = row.value
                canvas.text(row.hours, rowX, rowY, size, .regular, .secondary, fit: cell - canvas.measure(value, size, .semibold) - 4)
                canvas.text(value, rowX + cell, rowY, size, .semibold, align: .right)
            }
            canvas.text(item.2, x, y + 17 + Double(min(item.1.count, most)) * rowHeight, 8, .semibold)
        }
        return y + 17 + Double(most) * rowHeight + 11
    }

    // MARK: Personal page

    private mutating func personalPage() -> Double {
        canvas.text(say("My \(dayCount) days", "Мої \(dayCount) днів"), left, 26, 22, .bold, .title)
        canvas.text(period + (period.hasSuffix(".") ? " " : ". ") + say("In short, for myself", "Коротко, для себе"), left, 53, 10.5, .regular, .secondary)
        canvas.line(left, 72, right, 72, .title, 1.2)
        guard analytics.hasData else { return noReadings(90) }
        var y = personalRange(86)
        y = personalRepeats(y)
        y = personalGrid(y)
        y = personalTiles(y)
        guard y + 62 <= Self.contentLimit else { return y }
        canvas.text(say("My notes", "Мої нотатки"), left, y, 11.5, .bold, .title)
        y += 32
        while y <= min(Self.contentLimit - 8, 760) {
            canvas.line(left, y, right, y, .outline, 0.6)
            y += 20
        }
        return y - 12
    }

    private mutating func personalRange(_ top: Double) -> Double {
        let counts = total
        let shares = ProportionalIntegerAllocator.allocate(counts.bands.map(Double.init), total: 1000).map { Double($0) / 10 }
        let share = percent(shares[2])
        canvas.text(share, left, top - 6, 46, .bold)
        let x = left + canvas.measure(share, 46, .bold) + 14
        canvas.text(say("of the time glucose was in range, ", "часу глюкоза була в діапазоні ") + rangeText, x, top + 4, 13, .semibold, fit: right - x)
        var note = ""
        if let previous = analytics.advancedMetrics?.comparison?.previous {
            note = say("In the \(dayCount) days before it was \(number(previous.inRangePercent))%. ", "За попередні \(dayCount) днів було \(number(previous.inRangePercent))%. ")
        }
        note += say("Average ", "Середня ") + glucose(analytics.averageMgDl) + " " + glucoseUnit + ", GMI " + gmiText(analytics.averageMgDl) + "."
        canvas.text(note, x, top + 23, 10, .regular, .secondary, fit: right - x)
        let y = top + 54
        canvas.shares(counts, left, y, width, 20, spacing: 4)
        canvas.text(configuration.text(.low).lowercased(with: language.locale) + " " + number(shares[0] + shares[1]) + "%", left, y + 25, 9, .semibold)
        canvas.text(configuration.text(.inRange).lowercased(with: language.locale) + " " + number(shares[2]) + "%", left + width / 2, y + 25, 9, .semibold, align: .center)
        canvas.text(configuration.text(.high).lowercased(with: language.locale) + " " + number(shares[3] + shares[4]) + "%", right, y + 25, 9, .semibold, align: .right)
        return y + 55
    }

    private mutating func personalRepeats(_ top: Double) -> Double {
        canvas.text(say("What repeats", "Що повторюється"), left, top, 14, .bold, .title)
        let lows = analytics.insights.recurringLows, highs = analytics.insights.recurringHighs
        var cards: [(GlucoseReportInsights.RecurringEpisodes, Bool)] = []
        if let low = lows.first { cards.append((low, true)) }
        if let high = highs.first { cards.append((high, false)) }
        if cards.count == 1, let other = lows.dropFirst().first.map({ ($0, true) }) ?? highs.dropFirst().first.map({ ($0, false) }) { cards.append(other) }
        let y = top + 24
        guard !cards.isEmpty else {
            canvas.text(say("Nothing repeated in the same hours on 3 days or more.", "Нічого не повторювалося в ті самі години 3 дні чи більше."), left, y, 10)
            return y + 30
        }
        let card = (width - 12) / 2
        for (index, item) in cards.enumerated() {
            let (repeated, isLow) = item
            let x = left + Double(index) * (card + 12), inner = card - 24
            canvas.rect(x, y, card, 92, .panel, radius: 8)
            canvas.share(x + 12, y + 13, 14, 13, isLow ? .low : .veryHigh, spacing: 3)
            canvas.text((isLow ? say("Low ", "Низька ") : say("Very high ", "Дуже висока ")) + timeOfDay(repeated.startHour), x + 33, y + 11, 13, .bold, fit: inner - 21)
            canvas.text(say("Started between ", "Починалася між ") + clock(repeated.startHour) + say(" and ", " і ") + clock(repeated.startHour + GlucoseReportInsights.blockHours),
                        x + 12, y + 33, 10, fit: inner)
            canvas.dots(repeated.days, of: dayCount, x + 12, y + 50, isLow ? .low : .veryHigh)
            canvas.text(outOf(repeated.days), x + card - 12, y + 49.5, 10, .bold, align: .right, fit: inner - 118)
            canvas.text(detailsOfRepeat(repeated, isLow: isLow), x + 12, y + 69, 9, .regular, .secondary, fit: inner)
        }
        return y + 110
    }

    private func timeOfDay(_ hour: Int) -> String {
        switch hour {
        case ..<6: return say("at night", "вночі")
        case ..<12: return say("in the morning", "зранку")
        case ..<18: return say("in the afternoon", "удень")
        default: return say("in the evening", "увечері")
        }
    }

    private func detailsOfRepeat(_ repeated: GlucoseReportInsights.RecurringEpisodes, isLow: Bool) -> String {
        if !isLow, let meal = GlucoseReportInsights.Meal.at(hour: repeated.startHour),
           let rise = analytics.insights.mealRises.first(where: { $0.meal == meal }) {
            let after: String
            switch meal {
            case .breakfast: after = say("After breakfast", "Після сніданку")
            case .lunch: after = say("After lunch", "Після обіду")
            case .dinner: after = say("After dinner", "Після вечері")
            }
            return after + say(" it rose by \(glucose(rise.averageRiseMgDl)) on average", " підіймалася в середньому на \(glucose(rise.averageRiseMgDl))")
        }
        let hours = repeated.startHour ..< repeated.startHour + GlucoseReportInsights.blockHours
        let episodes = analytics.episodes.filter {
            ($0.kind == .low) == isLow && (isLow || $0.isSevere) && hours.contains(calendar.component(.hour, from: $0.start))
        }
        guard !episodes.isEmpty else { return say("Each shorter than 15 minutes", "Щоразу коротше ніж 15 хвилин") }
        let lengths = episodes.map(\.durationMinutes).sorted()
        let typical = duration(lengths[lengths.count / 2])
        let values = episodes.map(\.extremeMgDl)
        return isLow ? say("Usually lasted \(typical), the lowest was \(glucose(values.min() ?? 0))", "Типово тривала \(typical), найнижча \(glucose(values.min() ?? 0))")
            : say("Usually lasted \(typical), the highest was \(glucose(values.max() ?? 0))", "Типово тривала \(typical), найвища \(glucose(values.max() ?? 0))")
    }

    private mutating func personalGrid(_ top: Double) -> Double {
        let all = analytics.dailySummaries
        let shown = all.count > GlucoseReportDetail.maximumGridDays ? Array(all.suffix(28)) : all
        canvas.text(say("When exactly", "Коли саме"), left, top, 14, .bold, .title)
        canvas.text((shown.count < all.count ? say("the last 28 days; ", "останні 28 днів; ") : "") + say("a row is a day, a cell is an hour", "рядок: день, клітинка: година"),
                    right, top + 5, 9, .regular, .secondary, align: .right)
        let gridX = left + 74, hourWidth = (width - 114) / 24
        for hour in stride(from: 0, to: 24, by: 3) {
            canvas.text(clock(hour), gridX + Double(hour) * hourWidth, top + 23, 8, .regular, .secondary)
        }
        canvas.text(configuration.text(.inRange).lowercased(with: language.locale), right, top + 23, 8, .regular, .secondary, align: .right, fit: 38)
        let y = top + 36
        let rowHeight = min(17, (Self.contentLimit - y - 90) / Double(max(shown.count, 1)))
        let size = min(9, rowHeight - 2)
        for (index, day) in shown.enumerated() {
            let rowY = y + Double(index) * rowHeight, textY = rowY + (rowHeight - size * 1.25) / 2
            canvas.text(shortWeekday(day.date) + ", " + text(day.date, template: "dMMM"), left, textY, size, isWeekend(day.date) ? .bold : .regular, fit: 68)
            if let shares = wholeShares(of: day.date) { canvas.text("\(shares[1])%", right, textY, size, .bold, align: .right) }
            let states = detail.hourStates[day.date] ?? Array(repeating: .noData, count: 24)
            for (hour, state) in states.enumerated() {
                let x = gridX + Double(hour) * hourWidth + 0.6, cellWidth = hourWidth - 1.2, cellHeight = rowHeight - 1.6
                let band: GlucoseReportBand
                switch state {
                case .noData:
                    canvas.frame(x + 0.4, rowY + 1.2, cellWidth - 0.8, cellHeight - 0.8, .rule, lineWidth: 0.6)
                    continue
                case .veryLow: band = .veryLow
                case .low: band = .low
                case .inRange: band = .inRange
                case .high: band = .high
                case .veryHigh: band = .veryHigh
                }
                canvas.share(x, rowY + 0.8, cellWidth, cellHeight, band, spacing: 3.2)
            }
        }
        let end = y + Double(shown.count) * rowHeight + 8
        canvas.text(say("Empty cell: the sensor sent almost no data. Low is marked from 15 minutes, high from half an hour.",
                        "Порожня клітинка: сенсор майже не передавав даних. Низька позначена від 15 хвилин, висока від пів години."),
                    left, end, 8, .regular, .secondary, fit: width)
        return end + 20
    }

    private mutating func personalTiles(_ y: Double) -> Double {
        let measured = measuredDays
        guard let best = measured.max(by: { $0.targetPercentage < $1.targetPercentage }),
              let worst = measured.min(by: { $0.targetPercentage < $1.targetPercentage }) else { return y }
        func name(_ day: GlucoseReportDailySummary) -> String { dayAndMonth(day.date) + ", " + (language == .ukrainian ? weekday(day.date).lowercased(with: language.locale) : weekday(day.date)) }
        func share(_ day: GlucoseReportDailySummary) -> String { "\(day.ranges.wholeShares[1])%" + say(" of the time", " часу") }
        let nights = analytics.episodes.filter { $0.kind == .low && calendar.component(.hour, from: $0.start) < 6 }.count
        let lows = analytics.lowEpisodes
        let tiles = [
            (say("Most in range", "Найбільше в діапазоні"), name(best), share(best)),
            (say("Least in range", "Найменше в діапазоні"), name(worst), share(worst)),
            (say("Low episodes", "Низьких епізодів"), lows.count == 0 ? say("none", "не було") : say("\(lows.count), \(nights) at night", "\(lows.count), з них \(nights) вночі"),
             lows.count == 0 ? "" : say("\(duration(lows.totalMinutes)) in all", "разом \(duration(lows.totalMinutes))"))
        ]
        let tile = (width - 16) / 3
        for (index, item) in tiles.enumerated() {
            let x = left + Double(index) * (tile + 8)
            canvas.frame(x, y, tile, 46, .rule, radius: 6)
            canvas.text(item.0, x + 10, y + 6, 8.4, .regular, .secondary, fit: tile - 20)
            canvas.text(item.1, x + 10, y + 17, 10.5, .bold, fit: tile - 20)
            canvas.text(item.2, x + 10, y + 31, 8.6, .regular, .secondary, fit: tile - 20)
        }
        return y + 60
    }
}
