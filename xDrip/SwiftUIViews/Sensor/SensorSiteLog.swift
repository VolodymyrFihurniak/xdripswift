//
//  SensorSiteLog.swift
//  xdrip
//
//  The wear-site log and, below it, the sensor history screen (docs/sensor-history.md).
//
//  Where on the body each sensor was worn: a private log kept on the phone, one line per sensor.
//  Port of xDrip+ `NewSensorLocation` / `Sensor.sensor_location` (NightscoutFoundation/xDrip, GPL-3.0), see
//  docs/sensor-site-log.md. xDrip+ asks the same list after a sensor start; here the choice is made (and can be
//  changed) in Sensor Management > Sensor site, and the sensors before it are listed for reference.
//
//  The log only records. It never says where the next sensor should go: that is medical advice the app cannot give.
//  Nothing is uploaded. The key is the sensor's start date, so the entry follows the sensor, not the transmitter.
//

import CoreData
import Foundation
import SwiftUI

// MARK: - Texts

enum SensorSiteTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("sensorSite." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Model

/// xDrip+'s list, without "I don't wish to share": a log that stays on the phone has nothing to hide, and clearing the
/// entry means the same.
enum SensorSite: String, Codable, CaseIterable {
    case upperArm
    case thigh
    case abdomen
    case lowerBack
    case buttocks
    case other

    var title: String {
        switch self {
        case .upperArm: return SensorSiteTexts.text("upperArm", "Upper arm")
        case .thigh: return SensorSiteTexts.text("thigh", "Thigh")
        case .abdomen: return SensorSiteTexts.text("abdomen", "Belly (abdomen)")
        case .lowerBack: return SensorSiteTexts.text("lowerBack", "Lower back")
        case .buttocks: return SensorSiteTexts.text("buttocks", "Buttocks")
        case .other: return SensorSiteTexts.text("other", "Other")
        }
    }
}

struct SensorSiteEntry: Codable, Equatable {
    /// The sensor's start date in whole seconds since 1970.
    var sensorStart: Int
    var site: SensorSite
    /// The person's own words for `.other`.
    var otherText: String?
    /// When the choice was last made, in whole seconds since 1970.
    var recorded: Int

    /// "Upper arm", or the person's own words for "Other".
    var summary: String {
        if site == .other, let text = otherText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return site.title
    }

    var sensorStartDate: Date { Date(timeIntervalSince1970: TimeInterval(sensorStart)) }
}

// MARK: - Store

final class SensorSiteLogStore {
    static let shared = SensorSiteLogStore()
    static let defaultsKey = "sensorSiteLog"
    /// The newest sensors kept; older ones are dropped when a new one is added.
    static let maximumEntries = 30
    /// The longest text kept for "Other".
    static let maximumOtherLength = 60

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(for sensorStart: Date) -> Int {
        Int(sensorStart.timeIntervalSince1970.rounded())
    }

    /// Every entry, newest sensor first. An unreadable value reads as an empty log.
    var entries: [SensorSiteEntry] {
        lock.lock()
        defer { lock.unlock() }
        return load().sorted { $0.sensorStart > $1.sensorStart }
    }

    func entry(forSensorStart date: Date) -> SensorSiteEntry? {
        let key = Self.key(for: date)
        return entries.first { $0.sensorStart == key }
    }

    /// The sensors before `date` (or all of them), newest first, at most `limit`.
    func recent(limit: Int, excluding date: Date? = nil) -> [SensorSiteEntry] {
        let excluded = date.map { Self.key(for: $0) }
        return Array(entries.filter { $0.sensorStart != excluded }.prefix(limit))
    }

    /// Sets the site of one sensor, replacing an earlier choice for it. Text of an "Other" is trimmed and cut.
    @discardableResult
    func set(_ site: SensorSite, other: String?, forSensorStart date: Date, now: Date = Date()) -> SensorSiteEntry {
        lock.lock()
        defer { lock.unlock() }
        let key = Self.key(for: date)
        var text: String?
        if site == .other, let other {
            let trimmed = String(other.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumOtherLength))
            text = trimmed.isEmpty ? nil : trimmed
        }
        let entry = SensorSiteEntry(sensorStart: key, site: site, otherText: text, recorded: Int(now.timeIntervalSince1970.rounded()))
        var all = load().filter { $0.sensorStart != key }
        all.append(entry)
        all.sort { $0.sensorStart > $1.sensorStart }
        save(Array(all.prefix(Self.maximumEntries)))
        return entry
    }

    func clear(forSensorStart date: Date) {
        lock.lock()
        defer { lock.unlock() }
        let key = Self.key(for: date)
        save(load().filter { $0.sensorStart != key })
    }

    private func load() -> [SensorSiteEntry] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([SensorSiteEntry].self, from: data) else { return [] }
        return decoded
    }

    private func save(_ entries: [SensorSiteEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

// MARK: - Screen

/// Sensor Management > Sensor site: choose where the current sensor is worn, and see where the earlier ones were.
struct SensorSiteView: View {
    let sensorStartDate: Date
    private let showsEarlierSensors: Bool
    let onChanged: () -> Void

    @State private var entry: SensorSiteEntry?
    @State private var otherText: String

    private let store = SensorSiteLogStore.shared

    /// - Parameter showsEarlierSensors: false when opened for a past sensor from the history, where the list would mislead.
    init(sensorStartDate: Date, showsEarlierSensors: Bool = true, onChanged: @escaping () -> Void) {
        self.sensorStartDate = sensorStartDate
        self.showsEarlierSensors = showsEarlierSensors
        self.onChanged = onChanged
        let existing = SensorSiteLogStore.shared.entry(forSensorStart: sensorStartDate)
        _entry = State(initialValue: existing)
        _otherText = State(initialValue: existing?.otherText ?? "")
    }

    var body: some View {
        List {
            Section {
                ForEach(SensorSite.allCases, id: \.self) { site in
                    Button {
                        choose(site)
                    } label: {
                        HStack {
                            Text(site.title)
                                .foregroundStyle(Color(.colorPrimary))
                            Spacer()
                            if entry?.site == site {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(ConstantsAppColors.toolbarAction)
                            }
                        }
                    }
                }

                if entry?.site == .other {
                    TextField(SensorSiteTexts.text("otherPlaceholder", "Where?"), text: $otherText)
                        .onChange(of: otherText) { saveOtherText() }
                }

                if entry != nil {
                    Button(role: .destructive) {
                        store.clear(forSensorStart: sensorStartDate)
                        entry = nil
                        otherText = ""
                        onChanged()
                    } label: {
                        Text(SensorSiteTexts.text("clear", "Clear"))
                    }
                }
            }

            let previous = store.recent(limit: 10, excluding: sensorStartDate)
            if showsEarlierSensors && !previous.isEmpty {
                Section(header: Text(SensorSiteTexts.text("previous", "Earlier sensors"))) {
                    ForEach(previous, id: \.sensorStart) { item in
                        HStack {
                            Text(Self.dateText(item.sensorStartDate))
                                .foregroundStyle(Color(.colorPrimary))
                            Spacer()
                            Text(item.summary)
                                .foregroundStyle(Color(.colorSecondary))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .navigationTitle(SensorSiteTexts.text("title", "Sensor site"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ site: SensorSite) {
        entry = store.set(site, other: site == .other ? otherText : nil, forSensorStart: sensorStartDate)
        onChanged()
    }

    private func saveOtherText() {
        guard entry?.site == .other else { return }
        entry = store.set(.other, other: otherText, forSensorStart: sensorStartDate)
        onChanged()
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

// MARK: - Sensor history

// Every sensor the app started, newest first: how long it worked, how close it was to the glucometer and where it was worn.
// Sensors come from Core Data, accuracy from `SensorAccuracyEngine` over the stored blood glucose checks, the source and
// algorithm from `SensorAccuracyLabelStore`, the site from `SensorSiteLogStore`. Automatic cleanup removes readings and
// checks after the retention period, so the compared pairs and the last reading of each sensor are also kept in a small
// file, written when the history is opened and before the cleanup runs.

enum SensorHistoryTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("sensorHistory." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

/// A sensor as stored by the app.
struct SensorHistorySensor: Equatable {
    let id: String
    let startDate: Date
    let endDate: Date?
    let lastReadingDate: Date?
}

/// One blood glucose check compared with a reading.
struct SensorHistoryPair: Codable, Equatable {
    let checkDate: Date
    let readingDate: Date
    let referenceMgDl: Double
    let readingMgDl: Double

    /// Two pairs of the same check have the same key.
    var checkKey: Int { Int(checkDate.timeIntervalSince1970.rounded()) }

    func accuracyPair(sensorID: String) -> SensorAccuracyPair {
        SensorAccuracyPair(checkDate: checkDate, readingDate: readingDate, referenceMgDl: referenceMgDl,
                           readingMgDl: readingMgDl, sensorID: sensorID)
    }
}

extension SensorHistoryPair {
    init(_ pair: SensorAccuracyPair) {
        self.init(checkDate: pair.checkDate, readingDate: pair.readingDate, referenceMgDl: pair.referenceMgDl,
                  readingMgDl: pair.readingMgDl)
    }
}

/// What is kept of one sensor after its readings and checks are cleaned up.
struct SensorHistoryRecord: Codable, Equatable {
    var lastReadingDate: Date?
    var pairs: [SensorHistoryPair]
}

/// One row of the history.
struct SensorHistoryItem: Identifiable, Equatable {
    let id: String
    let startDate: Date
    /// When the sensor was stopped in the app.
    let endDate: Date?
    let lastReadingDate: Date?
    /// Now for the active sensor, else its last reading, or without readings the time it was stopped.
    let workedUntil: Date
    let isActive: Bool
    let accuracy: SensorAccuracySummary?
    /// Some of the compared checks have since been cleaned up and come from the kept record.
    let includesRemovedChecks: Bool
    let source: String?
    let algorithmTitles: [String]

    var workedFor: TimeInterval { workedUntil.timeIntervalSince(startDate) }
}

enum SensorHistoryBuilder {
    /// A stopped sensor that ran for less than this without a single reading was a start by mistake and is not listed.
    static let minimumDurationWithoutReadings: TimeInterval = 60 * 60

    /// - Parameters:
    ///   - livePairs: checks compared with readings that are stored now, by sensor id.
    ///   - oldestReadingDate: the oldest sensor reading still stored. Cleanup removes the oldest data first, so a kept
    ///     pair from before it cannot be computed again; a kept pair from after it was deleted by the person.
    /// - Returns: the rows, newest sensor first, and the records to keep.
    static func build(sensors: [SensorHistorySensor],
                      livePairs: [String: [SensorHistoryPair]],
                      oldestReadingDate: Date?,
                      records: [String: SensorHistoryRecord],
                      labels: [String: SensorAccuracyLabel],
                      calibratedSensorIDs: Set<String>,
                      now: Date) -> (items: [SensorHistoryItem], records: [String: SensorHistoryRecord]) {
        let newestFirst = sensors.sorted { $0.startDate != $1.startDate ? $0.startDate > $1.startDate : $0.id < $1.id }
        // As `SensorsAccessor.fetchActiveSensor`: the newest sensor that was not stopped.
        let activeID = newestFirst.first { $0.endDate == nil }?.id

        var items = [SensorHistoryItem]()
        var kept = [String: SensorHistoryRecord]()
        var newerStart: Date?

        for sensor in newestFirst {
            let record = records[sensor.id]
            let live = livePairs[sensor.id] ?? []
            let liveKeys = Set(live.map { $0.checkKey })
            let removed = (record?.pairs ?? []).filter { pair in
                let cleanedUp = oldestReadingDate.map { pair.checkDate < $0 } ?? true
                return cleanedUp && !liveKeys.contains(pair.checkKey)
            }
            let pairs = (removed + live).sorted { $0.checkDate < $1.checkDate }
            // The newest readings are the last to be cleaned up, so a stored one is always right.
            let lastReading = sensor.lastReadingDate ?? record?.lastReadingDate

            let isActive = sensor.id == activeID
            let workedUntil = isActive
                ? max(now, sensor.startDate)
                : endOfUse(startDate: sensor.startDate, endDate: sensor.endDate, lastReading: lastReading, newerStart: newerStart)
            newerStart = sensor.startDate

            if lastReading != nil || !pairs.isEmpty {
                kept[sensor.id] = SensorHistoryRecord(lastReadingDate: lastReading, pairs: pairs)
            }

            if !isActive, lastReading == nil, pairs.isEmpty,
               workedUntil.timeIntervalSince(sensor.startDate) < minimumDurationWithoutReadings {
                continue
            }

            let label = labels[sensor.id]
            items.append(SensorHistoryItem(
                id: sensor.id,
                startDate: sensor.startDate,
                endDate: sensor.endDate,
                lastReadingDate: lastReading,
                workedUntil: workedUntil,
                isActive: isActive,
                accuracy: SensorAccuracySummary.make(from: pairs.map { $0.accuracyPair(sensorID: sensor.id) }),
                includesRemovedChecks: !removed.isEmpty,
                source: label?.source,
                algorithmTitles: algorithmTitles(label: label, calibrated: calibratedSensorIDs.contains(sensor.id))
            ))
        }

        return (items, kept)
    }

    /// The last reading, never later than the stop (or the next sensor's start when the stop was not recorded).
    static func endOfUse(startDate: Date, endDate: Date?, lastReading: Date?, newerStart: Date?) -> Date {
        var end = lastReading ?? endDate ?? newerStart ?? startDate
        if let limit = endDate ?? newerStart {
            end = min(end, limit)
        }
        return max(end, startDate)
    }

    /// Glucose model and, for a calibrated sensor, calibration mode, as in `SensorAccuracyGroup.algorithmTitles`.
    static func algorithmTitles(label: SensorAccuracyLabel?, calibrated: Bool) -> [String] {
        var titles = [String]()
        if let raw = label?.glucoseModelRaw, let model = Sibionics2GlucoseModel(rawValue: raw) { titles.append(model.title) }
        if calibrated, let raw = label?.calibrationModeRaw, let mode = Sibionics2CalibrationMode(rawValue: raw) { titles.append(mode.title) }
        return titles
    }
}

/// The kept records of the listed sensors, one JSON file in Application Support.
final class SensorHistoryStore: Sendable {
    static let shared = SensorHistoryStore()

    static var defaultURL: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return directory.appendingPathComponent("sensor-history.json")
    }

    private let url: URL
    private let lock = NSLock()

    init(url: URL = SensorHistoryStore.defaultURL) {
        self.url = url
    }

    /// An unreadable or missing file reads as no records.
    var records: [String: SensorHistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    /// Reads the records, lets `transform` replace them and writes the result, all under one lock.
    func update<Value>(_ transform: ([String: SensorHistoryRecord]) -> (Value, [String: SensorHistoryRecord])) -> Value {
        lock.lock()
        defer { lock.unlock() }
        let old = load()
        let (result, new) = transform(old)
        if new != old {
            save(new)
        }
        return result
    }

    private func load() -> [String: SensorHistoryRecord] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: SensorHistoryRecord].self, from: data) else { return [:] }
        return decoded
    }

    private func save(_ records: [String: SensorHistoryRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Reads the sensors, their last readings and their blood glucose checks from Core Data.
enum SensorHistoryLoader {
    static let maximumSensors = 60
    /// SQLite limits how deeply one predicate may nest, so the pairing windows are fetched in groups.
    private static let windowsPerFetch = 50

    static func load(coreDataManager: CoreDataManager, store: SensorHistoryStore = .shared, now: Date = Date()) async -> [SensorHistoryItem] {
        let context = coreDataManager.privateManagedObjectContext
        let labels = SensorAccuracyLabelStore.load()

        return await context.perform { () -> [SensorHistoryItem] in
            let sensorRequest: NSFetchRequest<Sensor> = Sensor.fetchRequest()
            sensorRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Sensor.startDate), ascending: false)]
            sensorRequest.fetchLimit = Self.maximumSensors
            let sensors = (try? context.fetch(sensorRequest)) ?? []

            let history = sensors.map { sensor in
                SensorHistorySensor(id: sensor.id, startDate: sensor.startDate, endDate: sensor.endDate,
                                    lastReadingDate: Self.readingDate(NSPredicate(format: "sensor == %@ AND calculatedValue != 0", sensor),
                                                                 newest: true, context: context))
            }

            let livePairs = Self.pairs(sensors: sensors, now: now, context: context)
            let oldestReading = Self.readingDate(NSPredicate(format: "sensor != nil"), newest: false, context: context)
            let calibrated = Self.calibratedSensorIDs(context: context)

            return store.update { records -> ([SensorHistoryItem], [String: SensorHistoryRecord]) in
                let built = SensorHistoryBuilder.build(sensors: history, livePairs: livePairs, oldestReadingDate: oldestReading,
                                                       records: records, labels: labels, calibratedSensorIDs: calibrated, now: now)
                return (built.items, built.records)
            }
        }
    }

    private static func readingDate(_ predicate: NSPredicate, newest: Bool, context: NSManagedObjectContext) -> Date? {
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = predicate
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: !newest)]
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first?.timeStamp
    }

    /// `SensorAccuracyEngine` over every blood glucose check, reading only the minutes around each of them.
    /// `sensors` are newest first.
    private static func pairs(sensors: [Sensor], now: Date, context: NSManagedObjectContext) -> [String: [SensorHistoryPair]] {
        let checkRequest: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
        checkRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: true)]
        checkRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "treatmentType == %@", NSNumber(value: TreatmentType.BgCheck.rawValue)),
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "treatmentdeleted == NO"),
                NSPredicate(format: "treatmentdeleted == nil")
            ]),
            NSPredicate(format: "value > 0")
        ])
        let checks = ((try? context.fetch(checkRequest)) ?? []).map { SensorAccuracyCheck(date: $0.date, mgDl: $0.value) }
        guard !checks.isEmpty else { return [:] }

        let lag = SensorAccuracyEngine.interstitialLag
        let tolerance = SensorAccuracyEngine.pairingTolerance
        let targets = checks.map { $0.date.addingTimeInterval(lag) }

        var readings = [SensorAccuracyReading]()
        var newerStart: Date?
        for sensor in sensors {
            let lower = sensor.startDate.addingTimeInterval(-tolerance)
            let upper = (sensor.endDate ?? newerStart ?? now).addingTimeInterval(tolerance)
            newerStart = sensor.startDate
            let mine = targets.filter { $0 >= lower && $0 <= upper }

            for first in stride(from: 0, to: mine.count, by: windowsPerFetch) {
                let windows = mine[first..<min(first + windowsPerFetch, mine.count)].map { target in
                    NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@",
                                target.addingTimeInterval(-tolerance) as NSDate, target.addingTimeInterval(tolerance) as NSDate)
                }
                let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                    NSPredicate(format: "sensor == %@ AND isSuppressedByFiveMinuteCadence == NO", sensor),
                    NSCompoundPredicate(orPredicateWithSubpredicates: windows)
                ])
                for reading in (try? context.fetch(request)) ?? [] {
                    let value = reading.finalValue
                    // The same limits as the values Statistics compares.
                    guard value >= ConstantsGlucoseChart.absoluteMinimumChartValueInMgdl, value <= 450 else { continue }
                    readings.append(SensorAccuracyReading(date: reading.timeStamp, mgDl: value, sensorID: sensor.id))
                }
            }
        }

        let calibrationRequest: NSFetchRequest<Calibration> = Calibration.fetchRequest()
        // A switched-off calibration no longer adjusts the readings, so its fingerstick is a fair check again.
        let disabled = CalibrationDisabledStore.ids()
        let calibrations = ((try? context.fetch(calibrationRequest)) ?? []).filter { !disabled.contains($0.id) }.map {
            SensorAccuracyCalibration(date: $0.timeStamp, mgDl: $0.bg)
        }

        let pairing = SensorAccuracyEngine.pair(checks: checks, readings: readings, calibrations: calibrations, now: now)
        return Dictionary(grouping: pairing.pairs) { $0.sensorID ?? "" }.mapValues { $0.map { SensorHistoryPair($0) } }
    }

    /// Sensors with a calibration that carries a curve (not a `NoCalibrator` placeholder).
    private static func calibratedSensorIDs(context: NSManagedObjectContext) -> Set<String> {
        let request: NSFetchRequest<Calibration> = Calibration.fetchRequest()
        request.predicate = NSPredicate(format: "sensorConfidence != 0 OR slopeConfidence != 0 OR slope != 0 OR intercept != 0")
        return Set(((try? context.fetch(request)) ?? []).map { $0.sensor.id })
    }
}

enum SensorHistoryFormatting {
    /// "13d 4h", "5h 20m" or "40m" in the app's short units.
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = Int(max(interval, 0) / 60)
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        if days > 0 { return "\(days)\(Texts_Common.dayshort) \(hours)\(Texts_Common.hourshort)" }
        if hours > 0 { return "\(hours)\(Texts_Common.hourshort) \(minutes % 60)\(Texts_Common.minuteshort)" }
        return "\(minutes)\(Texts_Common.minuteshort)"
    }

    static func dateAndTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func signedGlucose(_ mgDl: Double, usesMgDl: Bool) -> String {
        let text = GlucoseReportFormatting.glucose(abs(mgDl), usesMgDl: usesMgDl)
        // A bias that rounds to nothing carries no sign.
        if text == GlucoseReportFormatting.glucose(0, usesMgDl: usesMgDl) { return text }
        return (mgDl < 0 ? "-" : "+") + text
    }
}

// MARK: - History screens

/// Sensor Management > Sensor history.
struct SensorHistoryView: View {
    @State private var items: [SensorHistoryItem]?
    /// Bumped on every appearance, so a site chosen on a detail screen shows in its row.
    @State private var revision = 0

    var body: some View {
        List {
            if let items {
                if items.isEmpty {
                    Text(SensorHistoryTexts.text("empty", "No sensors yet."))
                        .foregroundStyle(Color(.colorSecondary))
                } else {
                    Section(footer: Text(SensorHistoryTexts.text("footer", "Accuracy compares glucometer checks with the reading 10 minutes later."))) {
                        ForEach(items) { item in
                            NavigationLink {
                                SensorHistoryDetailView(item: item)
                            } label: {
                                SensorHistoryRow(item: item, revision: revision)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(SensorHistoryTexts.text("title", "Sensor history"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { revision += 1 }
        .task {
            guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else {
                items = []
                return
            }
            items = await SensorHistoryLoader.load(coreDataManager: coreDataManager)
        }
    }
}

private struct SensorHistoryRow: View {
    let item: SensorHistoryItem
    let revision: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.source ?? Texts_Common.statisticsAccuracySensorFallback)
                    .foregroundStyle(Color(.colorPrimary))
                Spacer()
                Text(SensorHistoryFormatting.duration(item.workedFor))
                    .foregroundStyle(Color(.colorPrimary))
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))

            Text(period)
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))

            if !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private var period: String {
        let end = item.isActive ? SensorHistoryTexts.text("active", "Active") : SensorSiteView.dateText(item.workedUntil)
        return SensorSiteView.dateText(item.startDate) + " – " + end
    }

    private var details: String {
        var parts = [String]()
        if let accuracy = item.accuracy {
            parts.append(Texts_Common.statisticsAccuracyMard + " " + GlucoseReportFormatting.percentage(accuracy.mardPercent, decimals: 1))
            parts.append(String(format: Texts_Common.statisticsAccuracyCount, accuracy.count))
        }
        if let site = SensorSiteLogStore.shared.entry(forSensorStart: item.startDate)?.summary {
            parts.append(site)
        }
        return parts.joined(separator: " · ")
    }
}

/// One sensor of the history, with the choice of where it was worn.
struct SensorHistoryDetailView: View {
    let item: SensorHistoryItem

    @State private var site: String?

    private let usesMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    var body: some View {
        List {
            Section {
                row(SensorHistoryTexts.text("started", "Started"), SensorHistoryFormatting.dateAndTime(item.startDate))
                if !item.isActive, let endDate = item.endDate {
                    row(SensorHistoryTexts.text("stopped", "Stopped"), SensorHistoryFormatting.dateAndTime(endDate))
                }
                if let lastReading = item.lastReadingDate {
                    row(SensorHistoryTexts.text("lastReading", "Last reading"), SensorHistoryFormatting.dateAndTime(lastReading))
                }
                row(SensorHistoryTexts.text("worked", "Worked for"), SensorHistoryFormatting.duration(item.workedFor))
                if !item.algorithmTitles.isEmpty {
                    row(SensorHistoryTexts.text("algorithm", "Algorithm"), item.algorithmTitles.joined(separator: " · "))
                }
            }

            Section(header: Text(SensorHistoryTexts.text("accuracy", "Accuracy"))) {
                if let accuracy = item.accuracy {
                    row(Texts_Common.statisticsAccuracyMard, GlucoseReportFormatting.percentage(accuracy.mardPercent, decimals: 1))
                    row(Texts_Common.statisticsAccuracyMeanDifference, "±" + GlucoseReportFormatting.glucose(accuracy.meanAbsoluteDifferenceMgDl, usesMgDl: usesMgDl))
                    row(Texts_Common.statisticsAccuracyBias, SensorHistoryFormatting.signedGlucose(accuracy.meanDifferenceMgDl, usesMgDl: usesMgDl))
                    row(Texts_Common.statisticsAccuracyWithin1515, GlucoseReportFormatting.percentage(accuracy.within15Percent))
                    row(Texts_Common.statisticsAccuracyWithin2020, GlucoseReportFormatting.percentage(accuracy.within20Percent))
                    row(Texts_Common.statisticsAccuracyChecks, String(accuracy.count))
                    if item.includesRemovedChecks {
                        Text(SensorHistoryTexts.text("kept", "Includes checks whose data has since been removed."))
                            .font(.footnote)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                } else {
                    Text(SensorHistoryTexts.text("noChecks", "No glucometer checks to compare."))
                        .foregroundStyle(Color(.colorSecondary))
                }
            }

            Section {
                NavigationLink {
                    SensorSiteView(sensorStartDate: item.startDate, showsEarlierSensors: false, onChanged: { refreshSite() })
                } label: {
                    row(SensorSiteTexts.text("title", "Sensor site"), site ?? "-")
                }
            }
        }
        .navigationTitle(item.source ?? Texts_Common.statisticsAccuracySensorFallback)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshSite() }
    }

    private func refreshSite() {
        site = SensorSiteLogStore.shared.entry(forSensorStart: item.startDate)?.summary
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color(.colorPrimary))
            Spacer()
            Text(value)
                .foregroundStyle(Color(.colorSecondary))
                .multilineTextAlignment(.trailing)
        }
    }
}
