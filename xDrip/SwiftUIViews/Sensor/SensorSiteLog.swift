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

/// The side of the person's own body.
enum SensorSide: String, Codable, CaseIterable {
    case left, right

    var title: String {
        self == .left ? SensorSiteTexts.text("left", "left") : SensorSiteTexts.text("right", "right")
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
    /// Nil for "Other" and for an entry made before the app asked for the side.
    var side: SensorSide?

    /// "Upper arm, left", or the person's own words for "Other".
    var summary: String {
        if site == .other, let text = otherText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return side.map { site.title + ", " + $0.title } ?? site.title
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
    func set(_ site: SensorSite, side: SensorSide? = nil, other: String?, forSensorStart date: Date, now: Date = Date()) -> SensorSiteEntry {
        lock.lock()
        defer { lock.unlock() }
        let key = Self.key(for: date)
        var text: String?
        if site == .other, let other {
            let trimmed = String(other.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumOtherLength))
            text = trimmed.isEmpty ? nil : trimmed
        }
        let entry = SensorSiteEntry(sensorStart: key, site: site, otherText: text, recorded: Int(now.timeIntervalSince1970.rounded()),
                                    side: site == .other ? nil : side)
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

/// The places of the body scheme. An upper arm is shown from behind only, where a sensor is worn on it.
enum SensorSiteSpot {
    /// In the scheme's units (100 wide, 200 high), for the side at the viewer's left.
    static let front: [(site: SensorSite, x: Double, y: Double)] = [(.abdomen, 37, 84), (.thigh, 39, 134)]
    static let back: [(site: SensorSite, x: Double, y: Double)] = [(.upperArm, 20, 60), (.lowerBack, 37, 76), (.buttocks, 37, 104)]

    /// From the front the person's left is at the viewer's right.
    static func side(atViewersLeft: Bool, isFront: Bool) -> SensorSide {
        atViewersLeft == isFront ? .right : .left
    }
}

/// What the sensors worn at one site have in common.
struct SensorSiteSummary: Equatable, Identifiable {
    let site: SensorSite
    /// Every sensor with this site, the current one too.
    let count: Int
    /// Of the sensors that have ended.
    let averageDuration: TimeInterval?
    let mardPercent: Double?

    var id: SensorSite { site }

    /// The sites that were used, the most used first.
    static func make(entries: [SensorSiteEntry], items: [SensorHistoryItem]) -> [SensorSiteSummary] {
        let itemsByStart = Dictionary(items.map { (SensorSiteLogStore.key(for: $0.startDate), $0) }, uniquingKeysWith: { first, _ in first })
        return SensorSite.allCases.compactMap { site -> SensorSiteSummary? in
            let mine = entries.filter { $0.site == site }
            guard !mine.isEmpty else { return nil }
            let totals = SensorHistoryTotals(mine.compactMap { itemsByStart[$0.sensorStart] })
            return SensorSiteSummary(site: site, count: mine.count, averageDuration: totals.averageDuration, mardPercent: totals.mardPercent)
        }
        .sorted { $0.count > $1.count }
    }
}

/// Sensor Management > Sensor site: choose where the current sensor is worn, and see where the earlier ones were.
struct SensorSiteView: View {
    /// How far back the numbers on the scheme count.
    static let countedPeriod: TimeInterval = 183 * 24 * 60 * 60

    let sensorStartDate: Date
    private let showsEarlierSensors: Bool
    let onChanged: () -> Void

    @State private var entry: SensorSiteEntry?
    @State private var otherText: String
    @State private var earlier: [SensorSiteEntry]
    @State private var items: [SensorHistoryItem] = []

    private let store = SensorSiteLogStore.shared

    /// - Parameter showsEarlierSensors: false when opened for a past sensor from the history, where the numbers would mislead.
    init(sensorStartDate: Date, showsEarlierSensors: Bool = true, onChanged: @escaping () -> Void) {
        self.sensorStartDate = sensorStartDate
        self.showsEarlierSensors = showsEarlierSensors
        self.onChanged = onChanged
        let existing = SensorSiteLogStore.shared.entry(forSensorStart: sensorStartDate)
        _entry = State(initialValue: existing)
        _otherText = State(initialValue: existing?.otherText ?? "")
        _earlier = State(initialValue: showsEarlierSensors
            ? SensorSiteLogStore.shared.recent(limit: SensorSiteLogStore.maximumEntries, excluding: sensorStartDate) : [])
    }

    /// The earlier sensors that the scheme counts.
    private var counted: [SensorSiteEntry] {
        earlier.filter { $0.sensorStartDate > Date().addingTimeInterval(-Self.countedPeriod) }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        figure(isFront: true)
                        figure(isFront: false)
                    }
                    if showsEarlierSensors {
                        legend
                    }
                }
                .padding(.vertical, 6)
            }

            if let entry {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.summary)
                                .font(.headline)
                                .foregroundStyle(Color(.colorPrimary))
                            if let last = lastTimeText(entry) {
                                Text(last)
                                    .font(.footnote)
                                    .foregroundStyle(Color(.colorSecondary))
                            }
                        }
                        Spacer(minLength: 8)
                        Button(SensorSiteTexts.text("clear", "Clear"), role: .destructive) {
                            store.clear(forSensorStart: sensorStartDate)
                            self.entry = nil
                            otherText = ""
                            onChanged()
                        }
                        .buttonStyle(.borderless)
                    }
                    if entry.site == .other {
                        TextField(SensorSiteTexts.text("otherPlaceholder", "Where?"), text: $otherText)
                            .onChange(of: otherText) { saveOtherText() }
                    }
                }
            }

            if entry?.site != .other {
                Section {
                    Button(SensorSiteTexts.text("notOnScheme", "Another place, not on the scheme")) {
                        choose(.other, side: nil)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            let summaries = SensorSiteSummary.make(entries: earlier + [entry].compactMap { $0 }, items: items)
            if showsEarlierSensors && !summaries.isEmpty {
                Section {
                    ForEach(summaries) { summaryRow($0) }
                } header: {
                    Text(SensorSiteTexts.text("bySite", "By site"))
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                        .textCase(nil)
                } footer: {
                    Text(SensorSiteTexts.text("bySiteFooter", "Time worked and the mean difference from the glucometer (MARD), smaller is better."))
                }
            }
        }
        .listSectionSpacing(14)
        .navigationTitle(SensorSiteTexts.text("title", "Sensor site"))
        .navigationBarTitleDisplayMode(.large)
        .task {
            guard showsEarlierSensors, let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else { return }
            items = await SensorHistoryLoader.load(coreDataManager: coreDataManager)
        }
    }

    // MARK: The scheme

    private func figure(isFront: Bool) -> some View {
        VStack(spacing: 6) {
            Text(isFront ? SensorSiteTexts.text("front", "front") : SensorSiteTexts.text("back", "back"))
                .font(.subheadline)
                .foregroundStyle(Color(.colorSecondary))
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 100, geometry.size.height / 200)
                let left = (geometry.size.width - 100 * scale) / 2
                ZStack(alignment: .topLeading) {
                    BodyFigure()
                        .fill(Color(.systemFill))
                        .frame(width: 100 * scale, height: 200 * scale)
                        .offset(x: left)
                        .accessibilityHidden(true)
                    ForEach(isFront ? SensorSiteSpot.front : SensorSiteSpot.back, id: \.site) { spot in
                        ForEach([true, false], id: \.self) { atViewersLeft in
                            spotButton(spot.site, SensorSiteSpot.side(atViewersLeft: atViewersLeft, isFront: isFront))
                                .position(x: left + (atViewersLeft ? spot.x : 100 - spot.x) * scale, y: spot.y * scale)
                        }
                    }
                }
            }
            .frame(height: 270)
            HStack {
                Text(SensorSiteSpot.side(atViewersLeft: true, isFront: isFront).title)
                Spacer(minLength: 4)
                Text(SensorSiteSpot.side(atViewersLeft: false, isFront: isFront).title)
            }
            .font(.caption2)
            .foregroundStyle(Color(.colorSecondary))
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func spotButton(_ site: SensorSite, _ side: SensorSide) -> some View {
        let isChosen = entry?.site == site && entry?.side == side
        // The current sensor counts where it is, as it does in the list below.
        let count = counted.filter { $0.site == site && $0.side == side }.count + (isChosen && showsEarlierSensors ? 1 : 0)
        let color = isChosen ? ConstantsAppColors.normal : Color(.systemBlue)
        return Button {
            choose(site, side: side)
        } label: {
            ZStack {
                if isChosen {
                    Circle().fill(color.opacity(0.3)).frame(width: 34, height: 34)
                }
                if isChosen || count > 0 {
                    Circle().fill(color).frame(width: 26, height: 26)
                    if count > 0 {
                        Text("\(count)")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                    }
                } else {
                    Circle()
                        .strokeBorder(Color(.colorSecondary), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .frame(width: 26, height: 26)
                }
            }
            .frame(width: 37, height: 37)
            .contentShape(Rectangle())
        }
        // A plain button would hand its tap to the whole row of the list.
        .buttonStyle(.borderless)
        .accessibilityLabel(site.title + ", " + side.title)
        .accessibilityValue(count > 0 ? String(count) : "")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(SensorSiteTexts.text("countHint", "The number is how many sensors were there in half a year."))
            let withoutSide = counted.filter { $0.side == nil && $0.site != .other }.count
            if withoutSide > 0 {
                Text(String(format: SensorSiteTexts.text("withoutSide", "Recorded without a side, so not on the scheme: %ld"), withoutSide))
            }
            HStack(spacing: 14) {
                legendItem(SensorSiteTexts.text("legendNow", "now")) { Circle().fill(ConstantsAppColors.normal) }
                legendItem(SensorSiteTexts.text("legendBefore", "before")) { Circle().fill(Color(.systemBlue)) }
                legendItem(SensorSiteTexts.text("legendFree", "not used")) {
                    Circle().strokeBorder(Color(.colorSecondary), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Color(.colorSecondary))
    }

    private func legendItem(_ title: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 5) {
            mark().frame(width: 10, height: 10)
            Text(title)
        }
    }

    // MARK: Numbers

    /// "last here: 16 Nov 2026, 22 days".
    private func lastTimeText(_ entry: SensorSiteEntry) -> String? {
        guard showsEarlierSensors, entry.site != .other,
              let last = earlier.first(where: { $0.site == entry.site && $0.side == entry.side }) else { return nil }
        let date = Self.dateText(last.sensorStartDate)
        let worked = items.first { SensorSiteLogStore.key(for: $0.startDate) == last.sensorStart }.map { ", " + SensorHistoryFormatting.days($0.workedFor) } ?? ""
        return String(format: SensorSiteTexts.text("lastHere", "last here: %@"), date + worked)
    }

    private func summaryRow(_ summary: SensorSiteSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.site.title)
                    .foregroundStyle(Color(.colorPrimary))
                Text(String(format: SensorHistoryTexts.text("sensorCount", "Sensors: %ld"), summary.count))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 8)
            if let duration = summary.averageDuration {
                Text(SensorHistoryFormatting.days(duration))
                    .foregroundStyle(Color(.colorPrimary))
            }
            Text(summary.mardPercent.map { GlucoseReportFormatting.percentage($0, decimals: 1) } ?? "–")
                .fontWeight(.semibold)
                .foregroundStyle(Color(.colorPrimary))
                .frame(minWidth: 62, alignment: .trailing)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func choose(_ site: SensorSite, side: SensorSide?) {
        entry = store.set(site, side: side, other: site == .other ? otherText : nil, forSensorStart: sensorStartDate)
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

/// A plain standing figure, the same from both sides.
private struct BodyFigure: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 100
        var path = Path()
        func add(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) {
            path.addRoundedRect(in: CGRect(x: rect.minX + x * scale, y: rect.minY + y * scale, width: width * scale, height: height * scale),
                                cornerSize: CGSize(width: radius * scale, height: radius * scale))
        }
        add(39, 2, 22, 24, 11)
        add(45, 24, 10, 14, 3)
        add(26, 34, 48, 84, 13)
        for isLeft in [true, false] {
            add(isLeft ? 29 : 51, 100, 20, 98, 9)
            // An arm hangs a little away from the body.
            let arm = Path(roundedRect: CGRect(x: -6.5, y: 0, width: 13, height: 78), cornerRadius: 6.5)
            let turn = CGAffineTransform(translationX: isLeft ? 27 : 73, y: 37).rotated(by: isLeft ? 0.16 : -0.16)
            path.addPath(arm.applying(turn).applying(CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))))
        }
        return path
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
    /// How long this type of sensor is made to work; nil while no sensor of the type has told.
    let life: TimeInterval?

    var workedFor: TimeInterval { workedUntil.timeIntervalSince(startDate) }

    /// Whether an ended sensor worked its term. The last day counts as worked: it is when the next sensor goes on.
    var workedItsTerm: Bool? {
        guard !isActive, let life else { return nil }
        return workedFor >= life - 24 * 60 * 60
    }
}

/// Some sensors together.
struct SensorHistoryTotals: Equatable {
    let count: Int
    /// Of the sensors that have ended.
    let averageDuration: TimeInterval?
    /// Over every compared check, so a sensor with more checks weighs more.
    let mardPercent: Double?

    init(_ items: [SensorHistoryItem]) {
        count = items.count
        let ended = items.filter { !$0.isActive }
        averageDuration = ended.isEmpty ? nil : ended.reduce(0) { $0 + $1.workedFor } / Double(ended.count)
        let accuracies = items.compactMap(\.accuracy)
        let checks = accuracies.reduce(0) { $0 + $1.count }
        mardPercent = checks == 0 ? nil : accuracies.reduce(0) { $0 + $1.mardPercent * Double($1.count) } / Double(checks)
    }

    /// The sensors of each type, the most used type first. Sensors without a known type are left out.
    static func bySource(_ items: [SensorHistoryItem]) -> [(source: String, totals: SensorHistoryTotals)] {
        Dictionary(grouping: items.filter { $0.source != nil }) { $0.source ?? "" }
            .map { (source: $0.key, totals: SensorHistoryTotals($0.value)) }
            .sorted { $0.totals.count != $1.totals.count ? $0.totals.count > $1.totals.count : $0.source < $1.source }
    }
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

        // An older sensor did not store its term, so it takes the one of another sensor of its type.
        let lifeBySource = Dictionary(labels.values.compactMap { label in label.lifeDays.map { (label.source, $0) } }, uniquingKeysWith: max)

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
                algorithmTitles: algorithmTitles(label: label, calibrated: calibratedSensorIDs.contains(sensor.id)),
                life: label.flatMap { $0.lifeDays ?? lifeBySource[$0.source] }.map { $0 * 24 * 60 * 60 }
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

    /// "22 days", or hours for less than a day.
    static func days(_ interval: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        let hours = Int(max(interval, 0) / 3600)
        // Else 22 days would read as 3 weeks and 1 day.
        formatter.allowedUnits = hours >= 24 ? .day : .hour
        return formatter.string(from: hours >= 24 ? DateComponents(day: hours / 24) : DateComponents(hour: hours)) ?? duration(interval)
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
                    Section {
                        totalsCard(SensorHistoryTotals(items))
                    }
                    Section {
                        ForEach(items) { item in
                            NavigationLink {
                                SensorHistoryDetailView(item: item)
                            } label: {
                                SensorHistoryRow(item: item, longest: longest(of: item, in: items), revision: revision)
                            }
                        }
                    } header: {
                        header(SensorHistoryTexts.text("termAndAccuracy", "Time worked and accuracy"))
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if items.contains(where: { $0.workedItsTerm != nil }) {
                                HStack(spacing: 14) {
                                    legendItem(SensorHistoryRow.fullTermColor, SensorHistoryTexts.text("fullTerm", "worked its term"))
                                    legendItem(SensorHistoryRow.earlyColor, SensorHistoryTexts.text("endedEarly", "ended earlier"))
                                }
                            }
                            Text(SensorHistoryTexts.text("footer", "Accuracy compares glucometer checks with the reading 10 minutes later."))
                        }
                    }
                    let types = SensorHistoryTotals.bySource(items)
                    if types.count > 1 {
                        Section {
                            ForEach(types, id: \.source) { type in
                                typeRow(type.source, type.totals)
                            }
                        } header: {
                            header(SensorHistoryTexts.text("byType", "By type"))
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .listSectionSpacing(14)
        .navigationTitle(SensorHistoryTexts.text("title", "Sensor history"))
        .navigationBarTitleDisplayMode(.large)
        .onAppear { revision += 1 }
        .task {
            guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else {
                items = []
                return
            }
            items = await SensorHistoryLoader.load(coreDataManager: coreDataManager)
        }
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Color(.colorPrimary))
            .textCase(nil)
    }

    private func legendItem(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title)
        }
    }

    /// The scale of a bar without a known term: the longest sensor of the same type.
    private func longest(of item: SensorHistoryItem, in items: [SensorHistoryItem]) -> TimeInterval {
        items.filter { $0.source == item.source }.map(\.workedFor).max() ?? item.workedFor
    }

    private func totalsCard(_ totals: SensorHistoryTotals) -> some View {
        HStack(alignment: .top, spacing: 12) {
            figure("\(totals.count)", SensorHistoryTexts.text("totalSensors", "sensors"))
            figure(totals.averageDuration.map(SensorHistoryFormatting.days) ?? "–", SensorHistoryTexts.text("totalAverage", "on average"))
            figure(totals.mardPercent.map { GlucoseReportFormatting.percentage($0, decimals: 1) } ?? "–",
                   SensorHistoryTexts.text("totalDifference", "difference, MARD"))
        }
        .padding(.vertical, 6)
    }

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color(.colorPrimary))
            Text(title)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func typeRow(_ source: String, _ totals: SensorHistoryTotals) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(source)
                    .foregroundStyle(Color(.colorPrimary))
                Text(String(format: SensorHistoryTexts.text("sensorCount", "Sensors: %ld"), totals.count)
                    + (totals.averageDuration.map { ", " + SensorHistoryFormatting.days($0) } ?? ""))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 8)
            Text(totals.mardPercent.map { GlucoseReportFormatting.percentage($0, decimals: 1) } ?? "–")
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Color(.colorPrimary))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SensorHistoryRow: View {
    static let fullTermColor = Color(.systemBlue)
    static let earlyColor = ConstantsAppColors.caution

    let item: SensorHistoryItem
    /// The longest time that a sensor of this type worked.
    let longest: TimeInterval
    let revision: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.source ?? Texts_Common.statisticsAccuracySensorFallback)
                Spacer()
                Text([SensorHistoryFormatting.days(item.workedFor),
                      item.accuracy.map { GlucoseReportFormatting.percentage($0.mardPercent, decimals: 1) }].compactMap { $0 }.joined(separator: ", "))
                    .monospacedDigit()
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(Color(.colorPrimary))

            Text(details)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))

            bar
                .frame(height: 7)
                .padding(.top, 2)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// The time worked as a part of the term.
    private var bar: some View {
        let scale = max(item.life ?? longest, item.workedFor, 1)
        let color = item.isActive ? ConstantsAppColors.normal : item.workedItsTerm == false ? Self.earlyColor : Self.fullTermColor
        return GeometryReader { geometry in
            Capsule()
                .fill(color)
                .frame(width: max(7, geometry.size.width * item.workedFor / scale))
        }
        .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private var details: String {
        let end = item.isActive ? SensorHistoryTexts.text("now", "now") : SensorSiteView.dateText(item.workedUntil)
        var parts = [SensorSiteView.dateText(item.startDate) + " – " + end]
        if let site = SensorSiteLogStore.shared.entry(forSensorStart: item.startDate)?.summary {
            parts.append(site)
        }
        if item.workedItsTerm == false {
            parts.append(SensorHistoryTexts.text("endedEarly", "ended earlier"))
        }
        return parts.joined(separator: ", ")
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
