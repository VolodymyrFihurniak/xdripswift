//
//  WatchState.swift
//  xdrip
//
//  Created by Paul Plant on 21/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation

protocol WatchPayload: Codable {
    var asDictionary: [String: Any]? { get }
}

extension WatchPayload {
    var asDictionary: [String: Any]? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data, options: .allowFragments)).flatMap { $0 as? [String: Any] }
    }
}

/// current status data used to manage watch views
struct WatchStatus: WatchPayload, Equatable {
    var generatedAt: Double = Date().timeIntervalSince1970
    var isMgDl: Bool = true
    var urgentLowLimitInMgDl: Double = 60
    var lowLimitInMgDl: Double = 80
    var highLimitInMgDl: Double = 170
    var urgentHighLimitInMgDl: Double = 250
    var activeSensorDescription: String?
    var phoneBLECollectionPaused: Bool = false
    var sensorAgeInMinutes: Double = 0
    var sensorMaxAgeInMinutes: Double = 0
    var preferSensorCountdown: Bool = false
    var sensorNoiseStateRawValue: Int?
    var isMaster: Bool = true
    var followerDataSourceTypeRawValue: Int = 0
    var followerBackgroundKeepAliveTypeRawValue: Int = 0
    var followerConnectionStatusRawValue: String?
    var timeStampOfLastFollowerConnection: Double?
    var secondsUntilFollowerDisconnectWarning: Int?
    var timeStampOfLastHeartBeat: Double?
    var secondsUntilHeartBeatDisconnectWarning: Int?
    var keepAliveIsDisabled: Bool = false
    /// Experimental forecast for the watch chart.
    var experimentalForecast: ExperimentalCompanionForecast?
    /// Experimental line style for glucose on the watch chart.
    var experimentalGlucoseLine: Bool?
    /// The glucose band colours, as `GlucoseRangePalette.storageString`.
    var glucosePalette: String?

    var aidStatus: AIDStatus?
    var therapyMetrics: TherapyMetricsSnapshot? = nil
    /// The last 12 hours of treatments for the watch chart and log; nil from an iPhone app without them.
    var treatments: [WatchTreatment]? = nil
    /// Watch log commands the iPhone has saved or deleted lately, for the watch to take off its pending list.
    var savedTreatmentCommands: [String]? = nil
    var deletedTreatmentCommands: [String]? = nil
    /// The iPhone chart's treatment settings, followed by the watch chart.
    var showsTreatmentsOnChart: Bool? = nil
    var smallBolusTreatmentThreshold: Double? = nil
    var smallCarbTreatmentThreshold: Double? = nil
    var useSmallDoseTreatmentScale: Bool? = nil
    /// Alarms the watch app can snooze, and the end of "snooze all".
    var alarms: [WatchAlarm]? = nil
    var snoozeAllUntil: Double? = nil
    /// Present while the iPhone can take a fingerstick calibration now.
    var calibration: WatchCalibrationOffer? = nil
    /// Title of the sensor problem the iPhone's Home shows, if any.
    var sensorIssue: String? = nil
}

/// current BG chart data used to manage watch views
struct WatchBgReadings: WatchPayload, Equatable {
    var generatedAt: Double = Date().timeIntervalSince1970
    var hoursIncluded: Double = 12
    var bgReadingValues: [Double] = []
    var bgReadingDatesAsDouble: [Double] = []
    var slopeOrdinal: Int = 1
    var deltaValueInUserUnit: Double = 0
    var isMgDl: Bool? = nil
}

#if os(iOS)
extension WatchBgReadings {
    static let backgroundReadingSpacing = ConstantsBgSmoothing.fiveMinuteCadenceMinimumTimeBetweenReadingsInMinutes * 60

    // Keep the latest value and space older chart points like a five-minute CGM.
    func backgroundWindow(lookback: TimeInterval) -> Self {
        guard let latest = bgReadingDatesAsDouble.first else { return self }
        var window = self
        window.bgReadingDatesAsDouble = []
        window.bgReadingValues = []
        for (date, value) in zip(bgReadingDatesAsDouble, bgReadingValues) {
            if date < latest - lookback { break }
            if let previous = window.bgReadingDatesAsDouble.last, previous - date < Self.backgroundReadingSpacing { continue }
            window.bgReadingDatesAsDouble.append(date)
            window.bgReadingValues.append(value)
        }
        return window
    }
}
#endif

/// Compact AGP background data for the Watch main chart.
///
/// AGP is generated on iOS because the phone has Core Data access. The Watch only receives
/// minute-of-day percentile points, then maps them locally onto the current chart window.
/// Keeping the payload independent of chart width avoids stale endpoint redraws when the user
/// changes the visible hours.
struct WatchAGP: WatchPayload {
    var generatedAt: Double = Date().timeIntervalSince1970
    var requestID: Double = 0
    var visibleStartDateAsDouble: Double = 0
    var visibleEndDateAsDouble: Double = 0
    var dayCount: Int = 0
    var minuteOfDayValues: [Int] = []
    var p5Values: [Double] = []
    var p25Values: [Double] = []
    var medianValues: [Double] = []
    var p75Values: [Double] = []
    var p95Values: [Double] = []
}

// MARK: - Treatments on the watch
//
// Glucy (formerly JugglucoNG) "Show journal entries on Wear charts and add quick carb logging" (#1248): the phone
// sends its recent treatments, the watch marks them on its chart and logs carbs and insulin. The watch never stores
// a treatment itself: an entry stays pending in its journal until the phone says it has saved it, and the phone
// applies each command once, however often it arrives.

/// One treatment as the watch shows it.
struct WatchTreatment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case carbs, insulin, basalInjection, bgCheck, note
    }

    /// Stable row id: the phone's row (`p12`), or the command id while the entry waits for the phone.
    var id: String
    var kind: Kind
    /// Seconds since 1970.
    var date: Double
    /// Grams, units or mg/dL; 0 for a note.
    var value: Double
    /// Note text, shortened like the phone chart's note label.
    var note: String? = nil
    /// Set on entries this watch logged: only those can be deleted from the watch.
    var commandID: String? = nil
}

/// One request from the watch to the phone.
struct WatchTreatmentCommand: Codable, Equatable {
    enum Action: String, Codable {
        case add, delete
    }

    static let payloadKey = "watchTreatmentCommands"

    /// Identifies the entry: the delete of an entry carries the id of its add.
    var id: String
    var action: Action
    var kind: WatchTreatment.Kind
    /// Seconds since 1970 of the treatment itself.
    var date: Double
    var value: Double
    /// When the watch asked, which limits how long it keeps resending.
    var queuedAt: Double

    /// Distinguishes the add and the delete of one entry.
    var key: String { "\(id)-\(action.rawValue)" }

    static func payload(_ commands: [WatchTreatmentCommand]) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(commands),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [:] }
        return [payloadKey: list]
    }

    static func commands(in payload: [String: Any]) -> [WatchTreatmentCommand] {
        guard let list = payload[payloadKey] as? [[String: Any]], JSONSerialization.isValidJSONObject(list),
              let data = try? JSONSerialization.data(withJSONObject: list),
              let commands = try? JSONDecoder().decode([WatchTreatmentCommand].self, from: data) else { return [] }
        return commands
    }
}

/// What the watch can log: the limits of the phone's Siri logging and Glucy's starting amounts.
enum WatchTreatmentInput {
    static func range(_ kind: WatchTreatment.Kind) -> ClosedRange<Double> {
        kind == .insulin ? 0.1...50 : 1...300
    }

    static func defaultAmount(_ kind: WatchTreatment.Kind) -> Double {
        kind == .insulin ? 2 : 20
    }

    /// Step of the minus and plus buttons.
    static func buttonStep(_ kind: WatchTreatment.Kind) -> Double {
        kind == .insulin ? 0.5 : 5
    }

    /// Step of the Digital Crown.
    static func crownStep(_ kind: WatchTreatment.Kind) -> Double {
        kind == .insulin ? 0.1 : 1
    }

    /// Whole grams or tenths of a unit, inside the range.
    static func rounded(_ value: Double, _ kind: WatchTreatment.Kind) -> Double {
        guard value.isFinite else { return defaultAmount(kind) }
        let scale: Double = kind == .insulin ? 10 : 1
        let clamped = min(max(value, range(kind).lowerBound), range(kind).upperBound)
        return (clamped * scale).rounded() / scale
    }

    /// The next multiple of the button step above or below `value`.
    static func stepped(_ value: Double, _ kind: WatchTreatment.Kind, up: Bool) -> Double {
        let step = buttonStep(kind)
        let ratio = value / step
        let moved = up ? (floor(ratio + 1e-9) + 1) * step : (ceil(ratio - 1e-9) - 1) * step
        return rounded(moved, kind)
    }

    /// What the phone saves: carbs or insulin in range, logged within the last week and not in the future.
    static func accepts(_ command: WatchTreatmentCommand, now: Date) -> Bool {
        (command.kind == .carbs || command.kind == .insulin)
            && command.value.isFinite && range(command.kind).contains(command.value)
            && command.date.isFinite && command.date <= now.timeIntervalSince1970 + 3600
            && command.date >= now.timeIntervalSince1970 - 7 * 24 * 3600
    }
}

/// What the phone has done with watch commands, so that a resent one is never applied twice.
struct WatchTreatmentLedger: Codable, Equatable {
    private struct Record: Codable, Equatable {
        var handledAt: Double
        /// The saved treatment; nil once deleted, or when the delete came first.
        var row: String?
    }

    enum Step: Equatable {
        /// An entry not seen before.
        case save
        case delete(row: String)
        /// A delete that overtook its add: remember it so that the add is ignored.
        case forget
        case done
    }

    /// Far longer than the watch keeps resending.
    private static let memory: TimeInterval = 30 * 24 * 3600
    private static let limit = 500
    /// How long a handled command is reported back to the watch.
    private static let reportWindow: TimeInterval = 7 * 24 * 3600
    private static let reportLimit = 60

    private var records: [String: Record] = [:]

    func step(for command: WatchTreatmentCommand) -> Step {
        guard let record = records[command.id] else { return command.action == .add ? .save : .forget }
        if command.action == .delete, let row = record.row { return .delete(row: row) }
        return .done
    }

    mutating func record(_ id: String, row: String?, now: Date) {
        let time = now.timeIntervalSince1970
        records[id] = Record(handledAt: time, row: row)
        records = records.filter { time - $0.value.handledAt < Self.memory }
        if records.count > Self.limit {
            let newest = records.sorted { $0.value.handledAt > $1.value.handledAt }.prefix(Self.limit)
            records = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
    }

    /// The command that saved each of these rows, where a command did.
    func commandIDs(byRow rows: [String]) -> [String: String] {
        let wanted = Set(rows)
        var result: [String: String] = [:]
        for (id, record) in records {
            if let row = record.row, wanted.contains(row) { result[row] = id }
        }
        return result
    }

    func saved(now: Date) -> [String] { reported(now: now) { $0.row != nil } }

    func deleted(now: Date) -> [String] { reported(now: now) { $0.row == nil } }

    private func reported(now: Date, where matches: (Record) -> Bool) -> [String] {
        let oldest = now.timeIntervalSince1970 - Self.reportWindow
        return records.filter { $0.value.handledAt >= oldest && matches($0.value) }
            .sorted { $0.value.handledAt == $1.value.handledAt ? $0.key < $1.key : $0.value.handledAt > $1.value.handledAt }
            .prefix(Self.reportLimit).map(\.key)
    }
}

/// The watch's copy of the treatments: the phone's list and what the phone has not confirmed yet.
struct WatchTreatmentJournal: Codable, Equatable {
    /// A row of the watch's log.
    struct Row: Equatable, Identifiable {
        var treatment: WatchTreatment
        var isPending: Bool
        var id: String { treatment.id }
    }

    /// Automatic resending stops after this long; the entry stays marked as waiting.
    private static let sendWindow: TimeInterval = 3 * 24 * 3600
    private static let listedWindow: TimeInterval = 12 * 3600

    private var phone: [WatchTreatment] = []
    private var pending: [WatchTreatmentCommand] = []

    /// Logs an entry and returns what to send to the phone; nil for an amount that cannot be logged.
    mutating func log(_ kind: WatchTreatment.Kind, value: Double, id: String, now: Date) -> WatchTreatmentCommand? {
        guard kind == .carbs || kind == .insulin, value.isFinite else { return nil }
        let time = now.timeIntervalSince1970
        let command = WatchTreatmentCommand(id: id, action: .add, kind: kind, date: time,
                                            value: WatchTreatmentInput.rounded(value, kind), queuedAt: time)
        pending.append(command)
        return command
    }

    /// Asks the phone to delete an entry this watch logged. The pending add, if any, is still sent: it may
    /// already be on its way, and the phone applies the delete whichever arrives first.
    mutating func delete(_ commandID: String, now: Date) -> WatchTreatmentCommand? {
        guard !pending.contains(where: { $0.id == commandID && $0.action == .delete }),
              let entry = phone.first(where: { $0.commandID == commandID })
                ?? pending.first(where: { $0.id == commandID }).map(Self.treatment) else { return nil }
        let command = WatchTreatmentCommand(id: commandID, action: .delete, kind: entry.kind, date: entry.date,
                                            value: entry.value, queuedAt: now.timeIntervalSince1970)
        pending.append(command)
        return command
    }

    /// The phone's list, nil when the message had none, and the command ids it has handled.
    mutating func receive(treatments: [WatchTreatment]?, saved: [String], deleted: [String]) {
        if let treatments { phone = treatments }
        let listed = Set(phone.compactMap(\.commandID))
        let savedIDs = Set(saved), deletedIDs = Set(deleted)
        pending.removeAll { command in
            command.action == .add
                ? savedIDs.contains(command.id) || deletedIDs.contains(command.id) || listed.contains(command.id)
                : deletedIDs.contains(command.id)
        }
        phone.removeAll { entry in entry.commandID.map(deletedIDs.contains) ?? false }
    }

    /// The last twelve hours, newest first, plus everything still waiting.
    func rows(now: Date) -> [Row] {
        let deleting = Set(pending.filter { $0.action == .delete }.map(\.id))
        let listed = Set(phone.compactMap(\.commandID))
        let oldest = now.timeIntervalSince1970 - Self.listedWindow
        var rows = phone.filter { entry in entry.date >= oldest && !(entry.commandID.map(deleting.contains) ?? false) }
            .map { Row(treatment: $0, isPending: false) }
        rows += pending.filter { $0.action == .add && !deleting.contains($0.id) && !listed.contains($0.id) }
            .map { Row(treatment: Self.treatment($0), isPending: true) }
        return rows.sorted { ($0.treatment.date, $0.id) > ($1.treatment.date, $1.id) }
    }

    /// Commands still worth sending, oldest first.
    func commandsToSend(now: Date) -> [WatchTreatmentCommand] {
        pending.filter { now.timeIntervalSince1970 - $0.queuedAt < Self.sendWindow }
    }

    private static func treatment(_ command: WatchTreatmentCommand) -> WatchTreatment {
        WatchTreatment(id: command.id, kind: command.kind, date: command.date, value: command.value, commandID: command.id)
    }
}

/// Chart marks for the watch, placed where the phone chart places them
/// (`GlucoseChartStateManager.makeTreatmentPoints`): carbs above the curve, insulin below it, notes on it and BG
/// checks at their own value.
enum WatchTreatmentPlacement {
    /// `ConstantsGlucoseChart.defaultOffsetTreatmentPositionFromBgMarker` and `doseTreatmentOffsetMultiplier`,
    /// which the watch app does not compile.
    static let markerOffset = 18.0
    static let doseOffsetMultiplier = 1.6

    static func points(for treatments: [WatchTreatment], readingDates: [Date], readingValues: [Double]) -> GlucoseChartTreatmentPoints {
        let readings = zip(readingDates, readingValues).map { (date: $0.0.timeIntervalSince1970, value: $0.1) }
            .sorted { $0.date < $1.date }
        let doseOffset = separationOffset(maximumReading: readingValues.max()) * doseOffsetMultiplier
        var points = GlucoseChartTreatmentPoints()
        for treatment in treatments {
            let glucose = glucose(at: treatment.date, readings: readings)
            func point(_ yValue: Double, label: String?, idPrefix: String) -> GlucoseChartTreatmentPoint {
                GlucoseChartTreatmentPoint(date: Date(timeIntervalSince1970: treatment.date), yValue: yValue,
                                           treatmentValue: treatment.value, label: label, notes: treatment.note, idPrefix: idPrefix)
            }
            switch treatment.kind {
            case .carbs:
                points.carbs.append(point(glucose + doseOffset, label: label(treatment), idPrefix: "carbs"))
            case .insulin:
                points.boluses.append(point(glucose - doseOffset, label: label(treatment), idPrefix: "bolus"))
            case .basalInjection:
                points.basalInjections.append(point(glucose - doseOffset, label: label(treatment), idPrefix: "basal-injection"))
            case .bgCheck:
                points.bgChecks.append(point(treatment.value, label: nil, idPrefix: "bg-check"))
            case .note:
                points.notes.append(point(glucose, label: treatment.note, idPrefix: "note"))
            }
        }
        return points
    }

    /// The phone's `treatmentSeparationOffset`: more room when the curve climbs high.
    private static func separationOffset(maximumReading: Double?) -> Double {
        switch maximumReading ?? 38 {
        case 0..<200: return markerOffset
        case 200..<300: return markerOffset + 5
        default: return markerOffset + 15
        }
    }

    /// The glucose at a time, between the two nearest readings; 120 without readings, as on the phone.
    private static func glucose(at date: Double, readings: [(date: Double, value: Double)]) -> Double {
        guard let first = readings.first, let last = readings.last else { return 120 }
        if date <= first.date { return first.value }
        if date >= last.date { return last.value }
        var lower = 0, upper = readings.count - 1
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if readings[middle].date <= date { lower = middle } else { upper = middle }
        }
        let interval = readings[upper].date - readings[lower].date
        guard interval > 0 else { return readings[lower].value }
        return readings[lower].value + (readings[upper].value - readings[lower].value) * ((date - readings[lower].date) / interval)
    }

    /// The amount alone, as the phone chart labels it.
    private static func label(_ treatment: WatchTreatment) -> String {
        treatment.value.formatted(.number.precision(.fractionLength(0...(treatment.kind == .insulin ? 2 : 0))))
    }
}

// MARK: - Alarm snooze from the watch

/// An alarm the watch app can snooze.
struct WatchAlarm: Codable, Equatable, Identifiable {
    /// `AlertKind` raw value.
    var id: Int
    var title: String
    /// Seconds since 1970; nil when not snoozed.
    var snoozedUntil: Double?
}

/// What the watch's log says under "Alarms".
enum WatchAlarmState: Equatable {
    /// The phone has not sent its alarms.
    case unknown
    case allSnoozed(until: Date)
    /// Titles of the snoozed alarms.
    case snoozed([String])
    case on(count: Int)

    init(alarms: [WatchAlarm], snoozeAllUntil: Date?, now: Date) {
        let snoozed = alarms.filter { ($0.snoozedUntil ?? 0) > now.timeIntervalSince1970 }
        if let snoozeAllUntil, snoozeAllUntil > now {
            self = .allSnoozed(until: snoozeAllUntil)
        } else if !snoozed.isEmpty {
            self = .snoozed(snoozed.map(\.title))
        } else {
            self = alarms.isEmpty ? .unknown : .on(count: alarms.count)
        }
    }
}

/// A snooze chosen in the watch app. It is only sent live: applied hours late, it would silence alarms unexpectedly.
struct WatchSnoozeCommand: Codable, Equatable {
    static let payloadKey = "watchSnoozeCommand"

    /// `AlertKind` raw value; nil for all alarms.
    var kind: Int?
    /// 0 ends the snooze.
    var minutes: Int
    /// When the watch asked, in seconds since 1970.
    var sentAt: Double

    init(kind: Int?, minutes: Int, sentAt: Double) {
        self.kind = kind
        self.minutes = minutes
        self.sentAt = sentAt
    }

    var payload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let dictionary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return [Self.payloadKey: dictionary]
    }

    init?(payload: [String: Any]) {
        guard let dictionary = payload[Self.payloadKey] as? [String: Any], JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let command = try? JSONDecoder().decode(WatchSnoozeCommand.self, from: data) else { return nil }
        self = command
    }

    /// Sent within the last five minutes, for at most the longest snooze the phone offers.
    func isCurrent(now: Date) -> Bool {
        abs(now.timeIntervalSince1970 - sentAt) <= 300 && (0...10080).contains(minutes)
    }
}

// MARK: - Recent readings on the watch

/// A row of the watch's reading list: Glucy's Wear "Readings", the newest 48 with their change.
struct WatchReadingRow: Equatable, Identifiable {
    var date: Date
    var value: Double
    /// Difference from the reading before; nil when that is more than 16 minutes older or missing.
    var change: Double?
    var id: Date { date }

    static let listedCount = 48

    /// `dates` and `values` are newest first.
    static func rows(dates: [Date], values: [Double], limit: Int = listedCount) -> [WatchReadingRow] {
        let count = min(dates.count, values.count)
        return (0..<min(count, limit)).map { index in
            var change: Double?
            if index + 1 < count, dates[index].timeIntervalSince(dates[index + 1]) <= 16 * 60 {
                change = values[index] - values[index + 1]
            }
            return WatchReadingRow(date: dates[index], value: values[index], change: change)
        }
    }
}

/// The end of the sensor's term on the watch.
enum WatchSensorTerm {
    /// `date` is when the sensor had this age, so the end does not move while the iPhone is away.
    static func end(maximumAgeInMinutes: Double, ageInMinutes: Double, at date: Date) -> Date {
        date.addingTimeInterval((maximumAgeInMinutes - ageInMinutes) * 60)
    }
}

/// What the big number page shows beside the value.
enum WatchBigNumber {
    /// Over how many minutes the sent change happened, or nil when the two newest readings do not give that change: in the
    /// background the iPhone sends fewer readings, and the change may be from a reading the watch does not have.
    static func changePeriod(dates: [Date], values: [Double], changeInUserUnit: Double, isMgDl: Bool) -> Int? {
        guard dates.count > 1, values.count > 1 else { return nil }
        let minutes = Int((dates[0].timeIntervalSince(dates[1]) / 60).rounded())
        guard (1...20).contains(minutes) else { return nil }
        let newest = values[0].mgDlToMmol(mgDl: isMgDl), previous = values[1].mgDlToMmol(mgDl: isMgDl)
        // In mmol/L the iPhone rounds both values before it takes their difference, and the watch does not.
        let changes = [newest - previous, newest.bgValueRounded(mgDl: isMgDl) - previous.bgValueRounded(mgDl: isMgDl)]
        return changes.contains { abs($0 - changeInUserUnit) < 0.01 } ? minutes : nil
    }

    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    static let hour: TimeInterval = 3600

    /// The readings of the last hour, oldest first, parted where more than 16 minutes are missing.
    static func lastHour(dates: [Date], values: [Double], now: Date) -> [[Point]] {
        var parts = [[Point]]()
        for (date, value) in zip(dates, values).reversed() where date > now.addingTimeInterval(-hour) && date <= now.addingTimeInterval(60) && value > 12 {
            if let last = parts.last?.last, date.timeIntervalSince(last.date) <= 16 * 60 {
                parts[parts.count - 1].append(Point(date: date, value: value))
            } else {
                parts.append([Point(date: date, value: value)])
            }
        }
        return parts
    }
}

// MARK: - Fingerstick calibration from the watch

struct WatchCalibrationOffer: Codable, Equatable {
    /// Why now may be a poor moment (unsteady glucose, noisy sensor); nil when it is fine.
    var warning: String?
}

/// The watch's calibration picker, in the user's unit. The iPhone checks the value again.
enum WatchCalibrationInput {
    static func range(isMgDl: Bool) -> ClosedRange<Double> {
        isMgDl ? 40...400 : 2.2...22.2
    }

    static func step(isMgDl: Bool) -> Double {
        isMgDl ? 1 : 0.1
    }

    static func rounded(_ value: Double, isMgDl: Bool) -> Double {
        guard value.isFinite else { return isMgDl ? 100 : 5.5 }
        let scale: Double = isMgDl ? 1 : 10
        let clamped = min(max(value, range(isMgDl: isMgDl).lowerBound), range(isMgDl: isMgDl).upperBound)
        return (clamped * scale).rounded() / scale
    }
}

/// A fingerstick typed on the watch. It is only sent live: the iPhone calibrates the latest reading with it,
/// so a value delivered later would calibrate the wrong reading.
struct WatchCalibrationCommand: Codable, Equatable {
    static let payloadKey = "watchCalibrationCommand"
    /// Reply key with the iPhone's refusal, absent on success.
    static let problemKey = "watchCalibrationProblem"

    /// In the watch's unit.
    var value: Double
    var isMgDl: Bool
    /// Seconds since 1970.
    var sentAt: Double

    init(value: Double, isMgDl: Bool, sentAt: Double) {
        self.value = value
        self.isMgDl = isMgDl
        self.sentAt = sentAt
    }

    var payload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self),
              let dictionary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return [Self.payloadKey: dictionary]
    }

    init?(payload: [String: Any]) {
        guard let dictionary = payload[Self.payloadKey] as? [String: Any], JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let command = try? JSONDecoder().decode(WatchCalibrationCommand.self, from: data) else { return nil }
        self = command
    }

    /// Sent within the last two minutes with a usable number.
    func isCurrent(now: Date) -> Bool {
        abs(now.timeIntervalSince1970 - sentAt) <= 120 && value.isFinite && value > 0
    }
}
