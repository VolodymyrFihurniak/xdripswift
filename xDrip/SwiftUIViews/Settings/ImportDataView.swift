//
//  ImportDataView.swift
//  xdrip
//
//  Created by Paul Plant on 14/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreData
import os
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Import Data Source

/// Defines the import destinations shown by Data Management so new providers can be added centrally.
enum ImportDataSource: String, CaseIterable, Identifiable {
    case nightscout
    case historyFile

    var id: Self { self }

    var title: String {
        switch self {
        case .nightscout: Texts_SettingsView.sectionTitleNightscout
        case .historyFile: HistoryImportTexts.title
        }
    }

}

// MARK: - Import Data View

struct ImportDataView: View {
    private let coreDataManager: CoreDataManager

    init(coreDataManager: CoreDataManager) {
        self.coreDataManager = coreDataManager
    }

    var body: some View {
        Form {
            Section {
                ForEach(ImportDataSource.allCases) { source in
                    NavigationLink {
                        destination(for: source)
                            .navigationTitle(source.title)
                            .navigationBarTitleDisplayMode(.large)
                    } label: {
                        Text(source.title)
                    }
                }
            }
        }
        .tint(ConstantsAppColors.navigationTint)
    }

    @ViewBuilder
    private func destination(for source: ImportDataSource) -> some View {
        switch source {
        case .nightscout:
            NightscoutImportView(coreDataManager: coreDataManager)
        case .historyFile:
            HistoryFileImportView(coreDataManager: coreDataManager)
        }
    }
}

// MARK: - History files (Glucy, Juggluco, CSV)

enum HistoryImportTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("historyImport." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }

    static var title: String { text("title", "Glucy, Juggluco or CSV file") }
}

/// One reading from a history file, in mg/dL.
struct HistoryFileReading: Equatable {
    let date: Date
    let mgDl: Double
    /// The file's unprocessed value, when it has one.
    let rawMgDl: Double?
    /// The sensor the file names, else the app that wrote the file.
    let sensor: String
}

/// What a row of a history file can become in Treatments.
enum HistoryFileTreatmentKind: String, CaseIterable, Identifiable {
    case insulin, basalInjection, carbs, exercise, bgCheck, note

    var id: String { rawValue }

    var treatmentType: TreatmentType {
        switch self {
        case .insulin: .Insulin
        case .basalInjection: .BasalInjection
        case .carbs: .Carbs
        case .exercise: .Exercise
        case .bgCheck: .BgCheck
        case .note: .Note
        }
    }

    /// Plausible values: units, grams, minutes or mg/dL.
    var valueRange: ClosedRange<Double> {
        switch self {
        case .insulin, .basalInjection: 0.001 ... 300
        case .carbs: 0.001 ... 1_000
        case .exercise: 1 ... 1_440
        case .bgCheck: 10 ... 1_000
        case .note: 0 ... 0
        }
    }
}

struct HistoryFileTreatment: Equatable {
    let date: Date
    let kind: HistoryFileTreatmentKind
    /// Units, grams, minutes or mg/dL by kind; 0 for a note.
    let value: Double
    let notes: String?
    /// The app that wrote the file.
    let source: String
}

/// A Juggluco amount. Its labels are the person's own, so the review screen asks what each one means.
struct HistoryFileAmount: Equatable {
    let date: Date
    let value: Double
    let label: String
}

struct HistoryFileContents: Equatable {
    var readings: [HistoryFileReading] = []
    var treatments: [HistoryFileTreatment] = []
    var amounts: [HistoryFileAmount] = []
    /// Rows without a usable time or value.
    var invalidRows = 0
    /// Rows the app has no place for (blood pressure, temporary basal).
    var unsupportedRows = 0

    var isEmpty: Bool { readings.isEmpty && treatments.isEmpty && amounts.isEmpty }

    mutating func append(_ other: HistoryFileContents) {
        readings += other.readings
        treatments += other.treatments
        amounts += other.amounts
        invalidRows += other.invalidRows
        unsupportedRows += other.unsupportedRows
    }
}

enum HistoryFileError: Error, Equatable {
    case empty
    case unknownColumns
}

/// Splits a CSV or TSV file into records of cells.
enum HistoryFileTable {
    static let tab = UInt8(ascii: "\t")

    /// Tab when the first line has one, else whichever of `;` and `,` it has more of.
    static func delimiter(of data: Data) -> UInt8 {
        let firstLine = data.prefix(while: { $0 != UInt8(ascii: "\n") })
        if firstLine.contains(tab) { return tab }
        var commas = 0
        var semicolons = 0
        var quoted = false
        for byte in firstLine {
            if byte == UInt8(ascii: "\"") {
                quoted.toggle()
            } else if !quoted {
                if byte == UInt8(ascii: ",") { commas += 1 }
                if byte == UInt8(ascii: ";") { semicolons += 1 }
            }
        }
        return semicolons > commas ? UInt8(ascii: ";") : UInt8(ascii: ",")
    }

    /// Calls `body` with every non-empty record. Comma and semicolon files use CSV quoting; a tab file has none.
    static func forEachRecord(in data: Data, delimiter: UInt8, _ body: ([String]) -> Void) {
        let bytes = [UInt8](data)
        let quote = UInt8(ascii: "\"")
        let quoting = delimiter != tab
        var record = [String]()
        var field = [UInt8]()
        var quoted = false

        func endField() {
            record.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
        }
        func takeRecord() -> [String]? {
            endField()
            defer { record.removeAll(keepingCapacity: true) }
            return record.count > 1 || record.first?.isEmpty == false ? record : nil
        }

        // A byte order mark, as spreadsheets write it.
        var index = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while index < bytes.count {
            let byte = bytes[index]
            if quoted {
                if byte != quote {
                    field.append(byte)
                } else if index + 1 < bytes.count, bytes[index + 1] == quote {
                    field.append(quote)
                    index += 1
                } else {
                    quoted = false
                }
            } else if quoting, byte == quote, field.isEmpty {
                quoted = true
            } else if byte == delimiter {
                endField()
            } else if byte == UInt8(ascii: "\n") {
                if let finished = takeRecord() { body(finished) }
            } else if byte != UInt8(ascii: "\r") {
                field.append(byte)
            }
            index += 1
        }
        if !field.isEmpty || !record.isEmpty, let finished = takeRecord() { body(finished) }
    }
}

/// Reads Glucy's CSV export, Juggluco's TSV exports and CSV files with date, time and glucose columns.
/// Columns are found by their names in the first row (Glucy `HistoryImportParser`).
enum HistoryFileParser {
    /// Values no higher than this are mmol/L when a file does not name the unit.
    static let highestMmol = 40.0
    /// Times outside this range are not readings: before 2000, or more than ten minutes ahead.
    static let earliest = Date(timeIntervalSince1970: 946_684_800)

    static func parse(_ data: Data, timeZone: TimeZone = .current, now: Date = Date()) throws -> HistoryFileContents {
        let delimiter = HistoryFileTable.delimiter(of: data)
        var reader: HistoryFileRowReader?
        var rejected = false
        HistoryFileTable.forEachRecord(in: data, delimiter: delimiter) { record in
            guard !rejected else { return }
            guard reader != nil else {
                reader = HistoryFileRowReader(header: record, timeZone: timeZone, now: now)
                rejected = reader == nil
                return
            }
            reader?.add(record)
        }
        guard !rejected else { throw HistoryFileError.unknownColumns }
        guard var finished = reader else { throw HistoryFileError.empty }
        return finished.finish()
    }

    static func number(_ text: String) -> Double? {
        var text = text
        if !text.contains("."), text.filter({ $0 == "," }).count == 1 {
            text = text.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// Epoch seconds or milliseconds, or `2026-12-29 07:30[:00]` or `29.12.2026 07:30`, with or without a zone.
    static func date(_ text: String, timeZone: TimeZone) -> Date? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let number = Double(text) {
            guard number.isFinite, number > 0 else { return nil }
            if number < 100_000_000_000 { return Date(timeIntervalSince1970: number) }
            if number < 100_000_000_000_000 { return Date(timeIntervalSince1970: number / 1_000) }
            return nil
        }
        var cursor = DateCursor(bytes: Array(text.utf8))
        guard let first = cursor.number(), let separator = cursor.take("-/."),
              let second = cursor.number(), cursor.take(String(UnicodeScalar(separator))) != nil,
              let third = cursor.number()
        else { return nil }
        let parts: (year: Int, month: Int, day: Int)
        if first.digits == 4 {
            parts = (first.value, second.value, third.value)
        } else if separator == UInt8(ascii: "."), third.digits == 4 {
            parts = (third.value, second.value, first.value)
        } else {
            // 01/02/2026 reads as either day or month first.
            return nil
        }
        guard cursor.take("T -,") != nil else { return nil }
        cursor.skipSpaces()
        guard let hour = cursor.number(), cursor.take(":") != nil, let minute = cursor.number() else { return nil }
        var seconds = 0
        if cursor.take(":") != nil {
            guard let value = cursor.number() else { return nil }
            seconds = value.value
            if cursor.take(".,") != nil { _ = cursor.number() }
        }
        cursor.skipSpaces()
        var zone = timeZone
        if cursor.take("Zz") != nil {
            zone = TimeZone(secondsFromGMT: 0) ?? timeZone
        } else if let sign = cursor.take("+-") {
            guard let hours = cursor.number() else { return nil }
            var offset = hours.digits > 2 ? (hours.value / 100) * 3_600 + (hours.value % 100) * 60 : hours.value * 3_600
            if hours.digits <= 2, cursor.take(":") != nil {
                guard let minutes = cursor.number() else { return nil }
                offset += minutes.value * 60
            }
            guard let named = TimeZone(secondsFromGMT: sign == UInt8(ascii: "-") ? -offset : offset) else { return nil }
            zone = named
        }
        guard cursor.isAtEnd, (1 ... 12).contains(parts.month), (1 ... 31).contains(parts.day),
              hour.value < 24, minute.value < 60, seconds <= 60
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: hour.value, minute: minute.value, second: seconds))
    }

    /// The meaning proposed for a Juggluco label; the person can change it before importing.
    static func suggestedKind(for label: String) -> HistoryFileTreatmentKind {
        let text = label.lowercased()
        let words = text.split(whereSeparator: { !$0.isLetter }).map(String.init)
        func mentions(_ parts: [String]) -> Bool { parts.contains { text.contains($0) } }
        if mentions(["carb", "dextro", "вугл"]) { return .carbs }
        if words.contains("long") || mentions(["basal", "базал", "тривал"]) { return .basalInjection }
        if let profile = InsulinProfile.matching(notes: text) {
            return InsulinProfile.basalChoices.contains(profile) ? .basalInjection : .insulin
        }
        if words.contains("fast") || words.contains("rapid") || mentions(["insul", "bolus", "болюс", "інсулін", "швидк"]) {
            return .insulin
        }
        if mentions(["blood", "finger", "кров", "глюкометр"]) { return .bgCheck }
        return .note
    }

    /// Juggluco amounts as treatments. A label without a chosen meaning is left out.
    static func treatments(from amounts: [HistoryFileAmount], kinds: [String: HistoryFileTreatmentKind]) -> (treatments: [HistoryFileTreatment], invalid: Int) {
        // The amounts file names no unit for fingersticks.
        let checksInMmol = (amounts.filter { kinds[$0.label] == .bgCheck }.map(\.value).max() ?? 0) <= highestMmol
        var treatments = [HistoryFileTreatment]()
        var invalid = 0
        for amount in amounts {
            guard let kind = kinds[amount.label] else { continue }
            var value = amount.value
            var notes: String? = amount.label
            switch kind {
            case .insulin, .basalInjection:
                notes = InsulinProfile.matching(notes: amount.label)?.shortName ?? amount.label
            case .bgCheck:
                value = checksInMmol ? amount.value * ConstantsBloodGlucose.mmollToMgdl : amount.value
                notes = nil
            case .note:
                value = 0
                notes = amount.label + " " + String(format: "%g", amount.value)
            case .carbs, .exercise:
                break
            }
            guard kind.valueRange.contains(value) else {
                invalid += 1
                continue
            }
            treatments.append(HistoryFileTreatment(date: amount.date, kind: kind, value: value, notes: notes, source: "Juggluco"))
        }
        return (treatments, invalid)
    }

    private struct DateCursor {
        let bytes: [UInt8]
        var index = 0

        var isAtEnd: Bool { index >= bytes.count }

        mutating func number() -> (value: Int, digits: Int)? {
            var value = 0
            var digits = 0
            while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57, digits < 9 {
                value = value * 10 + Int(bytes[index] - 48)
                digits += 1
                index += 1
            }
            return digits > 0 ? (value, digits) : nil
        }

        mutating func take(_ characters: String) -> UInt8? {
            guard index < bytes.count, characters.utf8.contains(bytes[index]) else { return nil }
            defer { index += 1 }
            return bytes[index]
        }

        mutating func skipSpaces() {
            while take(" ") != nil {}
        }
    }
}

/// The rows of one file, read by the column names of its header.
struct HistoryFileRowReader {
    private enum Format {
        case glucy, jugglucoReadings, jugglucoAmounts, table

        var sourceName: String {
            switch self {
            case .glucy: "Glucy"
            case .jugglucoReadings, .jugglucoAmounts: "Juggluco"
            case .table: "CSV"
            }
        }
    }

    private enum Unit {
        case mgDl, mmol

        init?(text: String) {
            let text = text.lowercased()
            if text.contains("mmol") || text.contains("ммоль") {
                self = .mmol
            } else if text.contains("mg") || text.contains("мг") {
                self = .mgDl
            } else {
                return nil
            }
        }

        func mgDl(_ value: Double) -> Double {
            self == .mmol ? value * ConstantsBloodGlucose.mmollToMgdl : value
        }
    }

    private struct Row {
        let date: Date
        let value: Double
        let raw: Double?
        let unit: Unit?
        let sensor: String
    }

    private struct Columns {
        var time: Int?
        /// Set when the date and the time are apart.
        var date: Int?
        var offset: Int?
        var value: Int?
        var raw: Int?
        var calibrated: Int?
        var unit: Int?
        var sensor: Int?
        var recordType: Int?
        var label: Int?
    }

    private let format: Format
    private let header: [String]
    private let columns: Columns
    private let fixedUnit: Unit?
    private let timeZone: TimeZone
    private let latest: Date
    private var contents = HistoryFileContents()
    private var rows: [Row] = []
    private var journal: [[String]] = []
    private var presets: [String: (name: String, countsTowardIOB: Bool?)] = [:]

    init?(header raw: [String], timeZone: TimeZone, now: Date) {
        let header = raw.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t")).lowercased()
        }
        func column(_ names: String...) -> Int? { header.firstIndex { names.contains($0) } }

        var columns = Columns()
        var fixedUnit: Unit?
        let format: Format
        if header.first == "sensorid" {
            format = .jugglucoReadings
            columns.time = column("unixtime")
            columns.value = column("mmol/l", "mg/dl", "both", "undetermined")
            columns.raw = column("raw")
            columns.sensor = 0
            // Juggluco names the column after its unit setting and writes mg/dL for every one but mmol/L.
            fixedUnit = columns.value.map { header[$0] == "mmol/l" ? .mmol : .mgDl }
        } else if header.first == "source", column("label") != nil {
            format = .jugglucoAmounts
            columns.time = column("unixtime")
            columns.value = column("value")
            columns.label = column("label")
        } else if header.first == "timestamp", column("value") != nil, column("unit") != nil {
            format = .glucy
            columns.time = 0
            columns.value = column("value")
            columns.raw = column("rawvalue")
            columns.calibrated = column("calibratedvalue")
            columns.unit = column("unit")
            columns.recordType = column("recordtype")
            columns.sensor = column("sensorserial")
        } else {
            // A treatments table (such as this app's own treatments export) is not a readings file.
            guard column("type", "тип") == nil else { return nil }
            format = .table
            columns.time = column("timestamp", "datetime", "date time", "date_time", "unixtime", "epoch")
            if columns.time == nil {
                columns.date = column("date", "дата")
                columns.time = column("time", "час")
                guard columns.date != nil else { return nil }
                columns.offset = column("utc offset", "зсув від utc")
            }
            columns.unit = column("unit", "одиниця")
            columns.value = header.firstIndex(where: HistoryFileRowReader.isGlucoseColumn)
                ?? (columns.unit == nil ? nil : column("value", "значення"))
            fixedUnit = columns.value.flatMap { Unit(text: header[$0]) }
        }
        guard columns.time != nil, columns.value != nil else { return nil }

        self.format = format
        self.header = header
        self.columns = columns
        self.fixedUnit = fixedUnit
        self.timeZone = timeZone
        latest = now.addingTimeInterval(10 * 60)
    }

    private static func isGlucoseColumn(_ name: String) -> Bool {
        if name.hasPrefix("glucose") || name.hasPrefix("глюкоза") || name.hasPrefix("blood glucose") { return true }
        let names: Set<String> = ["mg/dl", "mmol/l", "мг/дл", "ммоль/л", "sgv", "bg"]
        return names.contains(name)
    }

    mutating func add(_ record: [String]) {
        switch format {
        case .glucy:
            switch cell(record, columns.recordType).lowercased() {
            case "", "glucose": addReading(record)
            case "journal_entry": journal.append(record)
            case "journal_insulin_preset": addPreset(record)
            default: contents.unsupportedRows += 1
            }
        case .jugglucoReadings, .table:
            addReading(record)
        case .jugglucoAmounts:
            addAmount(record)
        }
    }

    mutating func finish() -> HistoryFileContents {
        // One unit for the whole file when it names none.
        let unnamed = rows.filter { $0.unit == nil }.map(\.value)
        let fallback: Unit = (unnamed.max() ?? 0) <= HistoryFileParser.highestMmol ? .mmol : .mgDl
        for row in rows {
            let unit = row.unit ?? fallback
            let mgDl = unit.mgDl(row.value)
            guard mgDl >= 10, mgDl <= 1_000 else {
                contents.invalidRows += 1
                continue
            }
            let raw = row.raw.map { unit.mgDl($0) }.flatMap { $0 > 0 && $0 <= 1_000 ? $0 : nil }
            let sensor = row.sensor.isEmpty || row.sensor == "unknown" ? format.sourceName : row.sensor
            contents.readings.append(HistoryFileReading(date: row.date, mgDl: mgDl, rawMgDl: raw, sensor: sensor))
        }
        // Presets come after the entries that name them.
        for record in journal {
            addJournalEntry(record)
        }
        return contents
    }

    private func cell(_ record: [String], _ index: Int?) -> String {
        guard let index, index < record.count else { return "" }
        return record[index].trimmingCharacters(in: .whitespaces)
    }

    private func cell(_ record: [String], named name: String) -> String {
        cell(record, header.firstIndex(of: name))
    }

    private func timestamp(_ text: String) -> Date? {
        guard let date = HistoryFileParser.date(text, timeZone: timeZone),
              date >= HistoryFileParser.earliest, date <= latest else { return nil }
        return date
    }

    private mutating func addReading(_ record: [String]) {
        var time = cell(record, columns.time)
        if columns.date != nil {
            time = [cell(record, columns.date), time, cell(record, columns.offset)]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        // Glucy puts what its screen showed, after calibration, in CalibratedValue.
        let value = HistoryFileParser.number(cell(record, columns.calibrated)).flatMap { $0 > 0 ? $0 : nil }
            ?? HistoryFileParser.number(cell(record, columns.value))
        guard let value, value > 0, let date = timestamp(time) else {
            contents.invalidRows += 1
            return
        }
        rows.append(Row(
            date: date,
            value: value,
            raw: HistoryFileParser.number(cell(record, columns.raw)),
            unit: fixedUnit ?? Unit(text: cell(record, columns.unit)),
            sensor: cell(record, columns.sensor)
        ))
    }

    private mutating func addAmount(_ record: [String]) {
        let label = cell(record, columns.label)
        guard let date = timestamp(cell(record, columns.time)),
              let value = HistoryFileParser.number(cell(record, columns.value)),
              !label.isEmpty
        else {
            contents.invalidRows += 1
            return
        }
        contents.amounts.append(HistoryFileAmount(date: date, value: value, label: label))
    }

    private mutating func addPreset(_ record: [String]) {
        // Glucy has written this row one cell short of its header since the header gained JournalOriginSource, so
        // the values sit one column to the left. The id is the first filled cell after the record type.
        guard let type = columns.recordType, let idColumn = header.firstIndex(of: "presetid"),
              let first = record.indices.first(where: { $0 > type && !cell(record, $0).isEmpty })
        else { return }
        let shift = first - idColumn
        func value(_ name: String) -> String {
            cell(record, header.firstIndex(of: name).map { $0 + shift })
        }
        let counts = value("presetcountstowardiob").lowercased()
        presets[cell(record, first)] = (value("presetname"), counts == "true" ? true : counts == "false" ? false : nil)
    }

    private mutating func addJournalEntry(_ record: [String]) {
        guard let date = timestamp(cell(record, columns.time)) else {
            contents.invalidRows += 1
            return
        }
        let title = cell(record, named: "journaltitle")
        let note = cell(record, named: "journalnote")
        let text = note.isEmpty ? title : note
        let amount = HistoryFileParser.number(cell(record, named: "journalamount"))
        switch cell(record, named: "journaltype").lowercased() {
        case "insulin":
            let preset = presets[cell(record, named: "journalinsulinpresetid")]
            let presetName = preset?.name ?? ""
            let profile = InsulinProfile.matching(notes: presetName) ?? InsulinProfile.matching(notes: title)
            // Glucy counts no basal or premixed insulin toward insulin on board.
            let isBasal = profile.map { InsulinProfile.basalChoices.contains($0) } ?? (preset?.countsTowardIOB == false)
            var name = profile?.shortName ?? (presetName.isEmpty ? title : presetName)
            if name.isEmpty, isBasal { name = InsulinProfile.longBasalGeneric.displayName }
            let notes = [name, note == name ? "" : note].filter { !$0.isEmpty }.joined(separator: " ")
            addTreatment(isBasal ? .basalInjection : .insulin, date: date, value: amount, notes: notes)
        case "carbs":
            addTreatment(.carbs, date: date, value: amount, notes: text)
        case "activity":
            let minutes = HistoryFileParser.number(cell(record, named: "journaldurationminutes")) ?? amount
            let intensity = cell(record, named: "journalintensity").lowercased()
            let token = ["light", "moderate", "intense"].contains(intensity) ? "intensity:" + intensity : ""
            addTreatment(.exercise, date: date, value: minutes, notes: [text, token].filter { !$0.isEmpty }.joined(separator: " "))
        case "fingerstick":
            addTreatment(.bgCheck, date: date, value: HistoryFileParser.number(cell(record, named: "journalglucosemgdl")), notes: note)
        case "note":
            guard !text.isEmpty else {
                contents.invalidRows += 1
                return
            }
            addTreatment(.note, date: date, value: 0, notes: text)
        default:
            contents.unsupportedRows += 1
        }
    }

    private mutating func addTreatment(_ kind: HistoryFileTreatmentKind, date: Date, value: Double?, notes: String) {
        guard let value, kind.valueRange.contains(value) else {
            contents.invalidRows += 1
            return
        }
        contents.treatments.append(HistoryFileTreatment(date: date, kind: kind, value: value, notes: notes.isEmpty ? nil : notes, source: format.sourceName))
    }
}

// MARK: - What the app already has

struct HistoryExistingTreatment {
    let date: Date
    let type: TreatmentType
    let value: Double
    let notes: String?
}

struct HistoryExistingData {
    /// Every reading around the file's period, oldest first.
    var readingTimes: [Date] = []
    /// The same without readings that earlier file imports added.
    var coveringTimes: [Date] = []
    var treatments: [HistoryExistingTreatment] = []
}

struct HistoryImportPlan: Equatable {
    var readings: [HistoryFileReading] = []
    var treatments: [HistoryFileTreatment] = []
    var readingsAlreadyThere = 0
    var treatmentsAlreadyThere = 0
    /// Older than the data retention period, so housekeeping would delete them again.
    var tooOld = 0
}

/// Decides what of a file is new. The app's own data wins: a period it already covers gets nothing from the file.
enum HistoryImportPlanner {
    /// Readings this close are the same measurement (as when restoring a backup).
    static let readingWindow: TimeInterval = 30
    /// Readings at most this far apart cover the time between them.
    static let coveredGap: TimeInterval = 15 * 60
    static let treatmentWindow: TimeInterval = 60
    static let readingIDPrefix = NightscoutImportService.fileImportedBgReadingIDPrefix

    static func readingID(_ reading: HistoryFileReading) -> String {
        readingIDPrefix + String(Int64((reading.date.timeIntervalSince1970 * 1_000).rounded()))
    }

    static func plan(readings: [HistoryFileReading], treatments: [HistoryFileTreatment], existing: HistoryExistingData, cutoff: Date) -> HistoryImportPlan {
        var plan = HistoryImportPlan()
        planReadings(readings, existing: existing, cutoff: cutoff, into: &plan)
        planTreatments(treatments, existing: existing, cutoff: cutoff, into: &plan)
        return plan
    }

    private static func planReadings(_ readings: [HistoryFileReading], existing: HistoryExistingData, cutoff: Date, into plan: inout HistoryImportPlan) {
        let times = existing.readingTimes
        let covering = existing.coveringTimes
        var next = 0
        var nextCovering = 0
        var lastAccepted: Date?
        for reading in readings.sorted(by: { $0.date < $1.date }) {
            guard reading.date >= cutoff else {
                plan.tooOld += 1
                continue
            }
            while next < times.count, times[next] < reading.date { next += 1 }
            while nextCovering < covering.count, covering[nextCovering] < reading.date { nextCovering += 1 }
            var isThere = false
            if next > 0 { isThere = reading.date.timeIntervalSince(times[next - 1]) <= readingWindow }
            if !isThere, next < times.count { isThere = times[next].timeIntervalSince(reading.date) <= readingWindow }
            if !isThere, let lastAccepted { isThere = reading.date.timeIntervalSince(lastAccepted) <= readingWindow }
            if !isThere, nextCovering > 0, nextCovering < covering.count {
                isThere = covering[nextCovering].timeIntervalSince(covering[nextCovering - 1]) <= coveredGap
            }
            guard !isThere else {
                plan.readingsAlreadyThere += 1
                continue
            }
            plan.readings.append(reading)
            lastAccepted = reading.date
        }
    }

    private static func planTreatments(_ treatments: [HistoryFileTreatment], existing: HistoryExistingData, cutoff: Date, into plan: inout HistoryImportPlan) {
        var known: [Int: [HistoryExistingTreatment]] = [:]
        func minute(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded(.down)) }
        func remember(_ treatment: HistoryExistingTreatment) {
            known[minute(treatment.date), default: []].append(treatment)
        }
        existing.treatments.forEach(remember)
        for treatment in treatments.sorted(by: { $0.date < $1.date }) {
            guard treatment.date >= cutoff else {
                plan.tooOld += 1
                continue
            }
            let type = treatment.kind.treatmentType
            let center = minute(treatment.date)
            let isThere = (center - 1 ... center + 1).contains { key in
                known[key]?.contains { other in
                    isSame(type: type, value: treatment.value, notes: treatment.notes, date: treatment.date, as: other)
                } == true
            }
            guard !isThere else {
                plan.treatmentsAlreadyThere += 1
                continue
            }
            plan.treatments.append(treatment)
            remember(HistoryExistingTreatment(date: treatment.date, type: type, value: treatment.value, notes: treatment.notes))
        }
    }

    private static func isSame(type: TreatmentType, value: Double, notes: String?, date: Date, as other: HistoryExistingTreatment) -> Bool {
        // A dose logged as bolus in one place and long-acting in another is still one dose.
        let insulin: [TreatmentType] = [.Insulin, .BasalInjection]
        guard other.type == type || (insulin.contains(type) && insulin.contains(other.type)),
              abs(other.date.timeIntervalSince(date)) <= treatmentWindow else { return false }
        if type == .Note { return (other.notes ?? "") == (notes ?? "") }
        // Fingersticks are kept in mg/dL after conversion from mmol/L.
        return abs(other.value - value) <= (type == .BgCheck ? 1 : 0.051)
    }
}

// MARK: - Writing

struct HistoryImportResult: Equatable {
    var readingsAdded = 0
    var treatmentsAdded = 0
    var readingsAlreadyThere = 0
    var treatmentsAlreadyThere = 0
    var tooOld = 0
}

@MainActor
struct HistoryImportWriter {
    let coreDataManager: CoreDataManager

    /// Housekeeping removes what is older than the retention period when the app starts.
    static func retentionCutoff(defaults: UserDefaults = .standard, now: Date = Date()) -> Date {
        guard defaults.automaticHousekeepingEnabled else { return .distantPast }
        return now.addingTimeInterval(-TimeInterval(defaults.retentionPeriodInDays) * 24 * 60 * 60)
    }

    /// Adds what is new, a batch at a time. Imported treatments count as already uploaded, and imported readings
    /// carry their own id prefix, so neither is sent to Nightscout.
    func run(
        readings: [HistoryFileReading],
        treatments: [HistoryFileTreatment],
        cutoff: Date,
        progress: (Double) -> Void
    ) async throws -> HistoryImportResult {
        // Rows still waiting in the main context must be in the store before they are compared.
        coreDataManager.saveChangesSynchronously()
        let existing = try await existingData(readings: readings, treatments: treatments)
        let plan = await Task.detached(priority: .userInitiated) {
            HistoryImportPlanner.plan(readings: readings, treatments: treatments, existing: existing, cutoff: cutoff)
        }.value

        let total = max(1, plan.readings.count + plan.treatments.count)
        let batchSize = 1_000
        var written = 0
        for start in stride(from: 0, to: plan.readings.count, by: batchSize) {
            let batch = Array(plan.readings[start ..< min(start + batchSize, plan.readings.count)])
            try await insert(readings: batch)
            written += batch.count
            progress(Double(written) / Double(total))
        }
        for start in stride(from: 0, to: plan.treatments.count, by: batchSize) {
            let batch = Array(plan.treatments[start ..< min(start + batchSize, plan.treatments.count)])
            try await insert(treatments: batch)
            written += batch.count
            progress(Double(written) / Double(total))
        }
        return HistoryImportResult(
            readingsAdded: plan.readings.count,
            treatmentsAdded: plan.treatments.count,
            readingsAlreadyThere: plan.readingsAlreadyThere,
            treatmentsAlreadyThere: plan.treatmentsAlreadyThere,
            tooOld: plan.tooOld
        )
    }

    private func existingData(readings: [HistoryFileReading], treatments: [HistoryFileTreatment]) async throws -> HistoryExistingData {
        let readingDates = readings.map(\.date)
        let treatmentDates = treatments.map(\.date)
        let context = coreDataManager.privateManagedObjectContext
        return try await context.perform {
            var existing = HistoryExistingData()
            if let first = readingDates.min(), let last = readingDates.max() {
                let request = NSFetchRequest<NSDictionary>(entityName: "BgReading")
                request.resultType = .dictionaryResultType
                request.includesPendingChanges = false
                request.propertiesToFetch = ["timeStamp", "id"]
                request.predicate = NSPredicate(
                    format: "timeStamp >= %@ AND timeStamp <= %@",
                    first.addingTimeInterval(-HistoryImportPlanner.coveredGap) as NSDate,
                    last.addingTimeInterval(HistoryImportPlanner.coveredGap) as NSDate
                )
                request.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
                for row in try context.fetch(request) {
                    guard let date = row["timeStamp"] as? Date else { continue }
                    existing.readingTimes.append(date)
                    if (row["id"] as? String)?.hasPrefix(HistoryImportPlanner.readingIDPrefix) != true {
                        existing.coveringTimes.append(date)
                    }
                }
            }
            if let first = treatmentDates.min(), let last = treatmentDates.max() {
                // Deleted entries count too, so importing a file again does not bring them back.
                let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
                request.predicate = NSPredicate(
                    format: "date >= %@ AND date <= %@",
                    first.addingTimeInterval(-HistoryImportPlanner.treatmentWindow) as NSDate,
                    last.addingTimeInterval(HistoryImportPlanner.treatmentWindow) as NSDate
                )
                existing.treatments = try context.fetch(request).map {
                    HistoryExistingTreatment(date: $0.date, type: $0.treatmentType, value: $0.value, notes: $0.notes)
                }
            }
            return existing
        }
    }

    private func insert(readings: [HistoryFileReading]) async throws {
        let context = coreDataManager.privateChildManagedObjectContext()
        try await context.perform {
            for item in readings {
                let reading = BgReading(
                    timeStamp: item.date,
                    sensor: nil,
                    calibration: nil,
                    rawData: item.rawMgDl ?? item.mgDl,
                    deviceName: item.sensor,
                    nsManagedObjectContext: context
                )
                reading.id = HistoryImportPlanner.readingID(item)
                reading.calculatedValue = item.mgDl
                reading.hideSlope = true
                reading.isSuppressedByFiveMinuteCadence = false
            }
            try context.save()
        }
        try await persist()
    }

    private func insert(treatments: [HistoryFileTreatment]) async throws {
        let context = coreDataManager.privateChildManagedObjectContext()
        try await context.perform {
            for item in treatments {
                let isNote = item.kind == .note || item.kind == .basalInjection
                let treatment = TreatmentEntry(
                    id: TreatmentEntry.EmptyId,
                    date: item.date,
                    value: item.value,
                    valueSecondary: 0,
                    treatmentType: item.kind.treatmentType,
                    uploaded: true,
                    nightscoutEventType: isNote ? ConstantsNightscout.noteEventType : nil,
                    enteredBy: item.source,
                    notes: item.notes,
                    nsManagedObjectContext: context
                )
                treatment.treatmentdeleted = false
            }
            try context.save()
        }
        try await persist()
    }

    private func persist() async throws {
        let mainContext = coreDataManager.mainManagedObjectContext
        try await mainContext.perform {
            if mainContext.hasChanges {
                try mainContext.save()
            }
        }
        let storeContext = coreDataManager.privateManagedObjectContext
        try await storeContext.perform {
            if storeContext.hasChanges {
                try storeContext.save()
            }
        }
    }
}

// MARK: - Review and import screen

/// What the review screen shows of the chosen files.
struct HistoryReadingsSummary: Equatable {
    let count: Int
    let first: Date
    let last: Date
    let lowest: Double
    let highest: Double

    init?(_ readings: [HistoryFileReading]) {
        guard let firstReading = readings.first else { return nil }
        var first = firstReading.date
        var last = firstReading.date
        var lowest = firstReading.mgDl
        var highest = firstReading.mgDl
        for reading in readings {
            first = min(first, reading.date)
            last = max(last, reading.date)
            lowest = min(lowest, reading.mgDl)
            highest = max(highest, reading.mgDl)
        }
        count = readings.count
        self.first = first
        self.last = last
        self.lowest = lowest
        self.highest = highest
    }
}

private struct HistoryFileUnreadable: Error {
    let fileName: String
}

@MainActor
final class HistoryFileImportViewModel: ObservableObject {
    @Published private(set) var contents: HistoryFileContents?
    @Published private(set) var summary: HistoryReadingsSummary?
    @Published var labelKinds: [String: HistoryFileTreatmentKind] = [:]
    @Published private(set) var result: HistoryImportResult?
    @Published private(set) var isWorking = false
    @Published private(set) var progress: Double?
    @Published var errorMessage: String?

    private let coreDataManager: CoreDataManager
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryDataManagement)

    init(coreDataManager: CoreDataManager) {
        self.coreDataManager = coreDataManager
    }

    var labels: [(label: String, count: Int)] {
        let counts = Dictionary(grouping: contents?.amounts ?? [], by: \.label).mapValues(\.count)
        return counts.keys.sorted().map { (label: $0, count: counts[$0] ?? 0) }
    }

    /// The file's own treatments plus Juggluco amounts as the person mapped them.
    var treatments: [HistoryFileTreatment] {
        guard let contents else { return [] }
        return contents.treatments + HistoryFileParser.treatments(from: contents.amounts, kinds: labelKinds).treatments
    }

    var hasSomethingToImport: Bool {
        summary != nil || !treatments.isEmpty
    }

    func open(_ selection: Result<[URL], Error>) {
        guard !isWorking else { return }
        let urls: [URL]
        do {
            urls = try selection.get()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        guard !urls.isEmpty else { return }
        isWorking = true
        Task {
            do {
                let contents = try await Task.detached(priority: .userInitiated) {
                    try HistoryFileImportViewModel.load(urls)
                }.value
                self.contents = contents
                summary = HistoryReadingsSummary(contents.readings)
                labelKinds = Dictionary(uniqueKeysWithValues: Set(contents.amounts.map(\.label)).map {
                    ($0, HistoryFileParser.suggestedKind(for: $0))
                })
                if contents.isEmpty {
                    self.contents = nil
                    errorMessage = HistoryImportTexts.text("nothing", "There is nothing to import in these files.")
                }
            } catch let error as HistoryFileUnreadable {
                errorMessage = String(format: HistoryImportTexts.text("unreadable", "%@ has no columns the app can read."), error.fileName)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    nonisolated static func load(_ urls: [URL]) throws -> HistoryFileContents {
        var contents = HistoryFileContents()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            do {
                contents.append(try HistoryFileParser.parse(data))
            } catch is HistoryFileError {
                throw HistoryFileUnreadable(fileName: url.lastPathComponent)
            }
        }
        return contents
    }

    func startImport() {
        guard let contents, !isWorking else { return }
        let treatments = self.treatments
        isWorking = true
        progress = 0
        Task {
            do {
                let writer = HistoryImportWriter(coreDataManager: coreDataManager)
                let result = try await writer.run(
                    readings: contents.readings,
                    treatments: treatments,
                    cutoff: HistoryImportWriter.retentionCutoff()
                ) { [weak self] fraction in
                    self?.progress = fraction
                }
                self.result = result
                trace(
                    "in history file import, added %{public}@ readings and %{public}@ treatments",
                    log: log,
                    category: ConstantsLog.categoryDataManagement,
                    type: .info,
                    result.readingsAdded.description,
                    result.treatmentsAdded.description
                )
            } catch {
                errorMessage = error.localizedDescription
                trace(
                    "in history file import, failed. error = %{public}@",
                    log: log,
                    category: ConstantsLog.categoryDataManagement,
                    type: .error,
                    String(describing: type(of: error))
                )
            }
            isWorking = false
            progress = nil
        }
    }
}

struct HistoryFileImportView: View {
    private static let successColor = Color.green

    @StateObject private var viewModel: HistoryFileImportViewModel
    @State private var isChoosingFiles = false

    init(coreDataManager: CoreDataManager) {
        _viewModel = StateObject(wrappedValue: HistoryFileImportViewModel(coreDataManager: coreDataManager))
    }

    var body: some View {
        Form {
            if let result = viewModel.result {
                resultSection(result)
            } else if viewModel.contents != nil {
                readingsSection
                treatmentsSection
                labelsSection
                skippedSection
                importSection
            } else {
                chooseSection
            }
        }
        .disabled(viewModel.isWorking)
        .overlay {
            if viewModel.isWorking {
                workingOverlay
            }
        }
        .fileImporter(
            isPresented: $isChoosingFiles,
            allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .data],
            allowsMultipleSelection: true
        ) { selection in
            viewModel.open(selection)
        }
        .alert(HistoryImportTexts.title, isPresented: errorIsPresented) {
            Button(Texts_Common.Ok) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .tint(ConstantsAppColors.navigationTint)
    }

    private var chooseSection: some View {
        Section {
            Button(HistoryImportTexts.text("chooseFiles", "Choose Files")) {
                isChoosingFiles = true
            }
        } footer: {
            Text(HistoryImportTexts.text("formats", "History exported by Glucy or Juggluco, or a CSV with date, time and glucose columns."))
        }
    }

    @ViewBuilder
    private var readingsSection: some View {
        if let summary = viewModel.summary {
            Section(Texts_SettingsView.cleanDataBgReadings) {
                LabeledContent(HistoryImportTexts.text("count", "Count"), value: summary.count.formatted())
                LabeledContent(Texts_SettingsView.cleanDataFrom, value: summary.first.formatted(date: .abbreviated, time: .shortened))
                LabeledContent(Texts_SettingsView.cleanDataUntil, value: summary.last.formatted(date: .abbreviated, time: .shortened))
                LabeledContent(HistoryImportTexts.text("range", "Range"), value: rangeDescription(summary))
            }
        }
    }

    @ViewBuilder
    private var treatmentsSection: some View {
        let treatments = viewModel.treatments
        if !treatments.isEmpty {
            Section(Texts_SettingsView.cleanDataTreatments) {
                ForEach(HistoryFileTreatmentKind.allCases) { kind in
                    let count = treatments.filter { $0.kind == kind }.count
                    if count > 0 {
                        LabeledContent(kind.treatmentType.asString(), value: count.formatted())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var labelsSection: some View {
        let labels = viewModel.labels
        if !labels.isEmpty {
            Section {
                ForEach(labels, id: \.label) { item in
                    Picker(item.label + " (" + item.count.formatted() + ")", selection: kindBinding(for: item.label)) {
                        Text(HistoryImportTexts.text("skip", "Do not import")).tag(HistoryFileTreatmentKind?.none)
                        ForEach(HistoryFileTreatmentKind.allCases) { kind in
                            Text(kind.treatmentType.asString()).tag(HistoryFileTreatmentKind?.some(kind))
                        }
                    }
                }
            } header: {
                Text(HistoryImportTexts.text("labels", "Juggluco Labels"))
            } footer: {
                Text(HistoryImportTexts.text("labelsFooter", "Exercise amounts are taken as minutes."))
            }
        }
    }

    @ViewBuilder
    private var skippedSection: some View {
        let invalid = (viewModel.contents?.invalidRows ?? 0)
        let unsupported = (viewModel.contents?.unsupportedRows ?? 0)
        if invalid + unsupported > 0 {
            Section {
                if invalid > 0 {
                    LabeledContent(Texts_SettingsView.nightscoutImportInvalid, value: invalid.formatted())
                }
                if unsupported > 0 {
                    LabeledContent(HistoryImportTexts.text("unsupported", "Blood pressure and temp basal"), value: unsupported.formatted())
                }
            }
        }
    }

    private var importSection: some View {
        Section {
            Button(Texts_SettingsView.dataManagementImportData) {
                viewModel.startImport()
            }
            .disabled(!viewModel.hasSomethingToImport)
        } footer: {
            Text(importFooter)
        }
    }

    private var importFooter: String {
        var lines = [HistoryImportTexts.text("localOnly", "Imported data is not sent to Nightscout or Loop.")]
        let treatments = viewModel.treatments
        if treatments.contains(where: { $0.kind == .insulin && $0.date > Date().addingTimeInterval(-6 * 60 * 60) }) {
            lines.append(HistoryImportTexts.text("recentInsulin", "Recent insulin doses count toward insulin on board."))
        }
        if !treatments.isEmpty, !UserDefaults.standard.nightscoutEnabled {
            lines.append(HistoryImportTexts.text("nightscoutFirst", "If you use Nightscout, set it up first, so its entries are not added twice."))
        }
        return lines.joined(separator: " ")
    }

    private func resultSection(_ result: HistoryImportResult) -> some View {
        Group {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(Self.successColor)
                    Text(HistoryImportTexts.text("done", "Import Finished"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(ConstantsUI.activeRowBackgroundColor)
            }
            Section(Texts_SettingsView.cleanDataBgReadings) {
                LabeledContent(Texts_SettingsView.nightscoutImportAdded, value: result.readingsAdded.formatted())
                LabeledContent(HistoryImportTexts.text("alreadyThere", "Already in the App"), value: result.readingsAlreadyThere.formatted())
            }
            Section(Texts_SettingsView.cleanDataTreatments) {
                LabeledContent(Texts_SettingsView.nightscoutImportAdded, value: result.treatmentsAdded.formatted())
                LabeledContent(HistoryImportTexts.text("alreadyThere", "Already in the App"), value: result.treatmentsAlreadyThere.formatted())
            }
            if result.tooOld > 0 {
                Section {
                    LabeledContent(HistoryImportTexts.text("tooOld", "Older Than Retention"), value: result.tooOld.formatted())
                } footer: {
                    Text(HistoryImportTexts.text("tooOldFooter", "Raise the retention period under Manage Data to keep older history."))
                }
            }
        }
    }

    private var workingOverlay: some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea()
            VStack(spacing: 16) {
                if let progress = viewModel.progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Self.successColor)
                        .frame(maxWidth: 280)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }
                Text(Texts_SettingsView.nightscoutImportKeepAppOpen)
                    .foregroundStyle(.white)
            }
            .padding(28)
        }
    }

    private func rangeDescription(_ summary: HistoryReadingsSummary) -> String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return summary.lowest.mgDlToMmolAndToString(mgDl: isMgDl) + " – " + summary.highest.mgDlToMmolAndToString(mgDl: isMgDl) + " " + unit
    }

    private func kindBinding(for label: String) -> Binding<HistoryFileTreatmentKind?> {
        Binding {
            viewModel.labelKinds[label]
        } set: {
            viewModel.labelKinds[label] = $0
        }
    }

    private var errorIsPresented: Binding<Bool> {
        Binding {
            viewModel.errorMessage != nil
        } set: { isPresented in
            if !isPresented { viewModel.errorMessage = nil }
        }
    }
}
