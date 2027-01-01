//
//  AlertsSettingsView.swift
//  xdrip
//
//  Created by Paul Plant on 22/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreBluetooth
import CoreData
import os
import SwiftUI
import UIKit
import UserNotifications

/// One visible alarm section backed by the persisted entries for a single AlertKind.
/// Keeping the kind with its rows avoids translating filtered UI positions back into enum raw values.
struct AlertsSettingsSection: Identifiable {
    let alertKind: AlertKind
    let entries: [AlertEntry]

    var id: Int { alertKind.rawValue }
}

// Rules for which alarms and rows are shown are kept with the list model.
@MainActor
final class AlertsSettingsViewModel: ObservableObject {
    @Published var reloadToken = UUID()

    private let coreDataManager: CoreDataManager
    private let alertEntriesAccessor: AlertEntriesAccessor
    private let alertTypesAccessor: AlertTypesAccessor
    private let sensorsAccessor: SensorsAccessor

    /// Keeps the Core Data accessors inside the list model so it can rebuild alarm groups.
    init(coreDataManager: CoreDataManager) {
        self.coreDataManager = coreDataManager
        self.alertEntriesAccessor = AlertEntriesAccessor(coreDataManager: coreDataManager)
        self.alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
        self.sensorsAccessor = SensorsAccessor(coreDataManager: coreDataManager)
    }

    /// Reads every persisted configuration, then exposes only the alarms that can fire for the current
    /// source and the battery family of the configured CGM. Hidden configurations remain stored so
    /// their settings survive a later change of sensor or mode.
    var sections: [AlertsSettingsSection] {
        let entriesPerAlertKind = alertEntriesAccessor.getAllEntriesPerAlertKind(alertTypesAccessor: alertTypesAccessor)
        let hasActiveSensor = sensorsAccessor.fetchActiveSensor() != nil

        return AlertKind.settingsAlertKinds(hasActiveSensor: hasActiveSensor).compactMap { alertKind in
            guard alertKind.rawValue < entriesPerAlertKind.count else { return nil }
            return AlertsSettingsSection(alertKind: alertKind, entries: entriesPerAlertKind[alertKind.rawValue])
        }
    }

    /// Refreshes the SwiftUI list after an alarm is added, edited or deleted.
    /// The rows are read again from Core Data through AlertEntriesAccessor.
    func reload() {
        reloadToken = UUID()
    }

    /// The request that opens an alarm: on the period that applies now.
    func editRequest(for section: AlertsSettingsSection, now: Date = Date()) -> AlertEntryEditRequest? {
        let minute = now.minutesSinceMidNightLocalTime()
        guard let entry = section.entries.last(where: { Int($0.start) <= minute }) ?? section.entries.first else { return nil }
        return AlertEntryEditRequest(alertEntry: entry, among: section.entries)
    }

    /// The last reading, when it is fresh enough to stand for now.
    var currentGlucose: BgReadingSnapshot? {
        BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadingSnapshots(limit: 1, fromDate: Date().addingTimeInterval(-12 * 60), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .first
    }
}

extension AlertsSettingsSection {
    /// Off as a whole, or with an alarm type that is off in every period: nothing would sound.
    var isOff: Bool {
        entries.first?.isDisabled ?? true || !entries.contains { $0.alertType.enabled }
    }

    /// When the alarm sounds, in words: "below 3.9, all day" or "12.0 from 00:00, 10.0 from 07:00".
    var summary: String {
        guard !isOff, let first = entries.first else { return Texts_Common.disabled }
        if entries.count == 1 {
            let condition = alertKind.conditionText(value: Int(first.value), triggerValue: Int(first.triggerValue))
            guard alertKind.supportsAlertSchedules(), let condition else { return condition ?? first.alertType.name }
            return condition + ", " + Texts_Alerts.allDay
        }
        return entries.map { entry in
            let value = entry.alertType.enabled ? alertKind.valueText(Int(entry.value)) : Texts_Common.disabled
            return String(format: Texts_Alerts.valueFromTime, value, Int(entry.start).convertMinutesToTimeAsString())
        }.joined(separator: ", ")
    }
}

extension AlertKind {
    /// A stored limit as the person reads it, without the unit.
    func valueText(_ stored: Int) -> String {
        valueIsABgValue()
            ? Double(stored).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
            : displayedAlertValue(fromStoredValue: stored).description
    }

    /// The next stored limit after one press of minus or plus, or nil at the end of what the alarm accepts.
    func steppedValue(from stored: Int, up: Bool, isMgDl: Bool) -> Int? {
        let sign = up ? 1.0 : -1.0
        if valueIsABgValue() {
            let shown = Double(stored).mgDlToMmol(mgDl: isMgDl)
            // One decimal in mmol/L, rounded to the nearest mg/dL so that the shown number always moves by one step.
            let next = isMgDl ? shown + sign : ((shown * 10).rounded() + sign) / 10
            let mgDl = next.mmolToMgdl(mgDl: isMgDl).rounded()
            guard mgDl > 0, mgDl < ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue else { return nil }
            return Int(mgDl)
        }
        let step: Double
        switch self {
        case .missedreading, .notlooping: step = 5
        case .dexcomG5BatteryLow, .dexcomG7BatteryLow: step = 10
        default: step = 1
        }
        let next = Double(displayedAlertValue(fromStoredValue: stored)) + sign * step
        guard next > 0, next < 32767, let value = storedAlertValue(fromDisplayedValue: next), value < 32767 else { return nil }
        return value
    }

    /// How often a low or high alarm would have sounded: each time glucose goes past the limit in the period, and
    /// again only after it has come back by the margin that also ends a snooze. Nil for the other alarms.
    /// - parameters:
    ///     - readings : oldest first, each with its minute of the day
    ///     - minutes : the minutes of the day when the limit applies
    func timesPast(limitMgDl: Double, readings: [(minute: Int, mgDl: Double)], minutes: Range<Int>, isMgDl: Bool) -> Int? {
        let isLow = self == .low || self == .verylow
        guard isLow || self == .high || self == .veryhigh else { return nil }
        let limit = limitMgDl.bgValueRounded(mgDl: isMgDl)
        var count = 0
        var isSounding = false
        for reading in readings where reading.mgDl > 0 {
            let value = reading.mgDl.bgValueRounded(mgDl: isMgDl)
            if isLow ? value < limit : value > limit {
                if !isSounding, minutes.contains(reading.minute) {
                    count += 1
                    isSounding = true
                }
            } else if AlertKind.episodeIsResolved(kind: self, valueMgDl: reading.mgDl, thresholdMgDl: limitMgDl) == true {
                isSounding = false
            }
        }
        return count
    }
}

struct AlertEntryEditRequest {
    let alertEntry: AlertEntry
    /// The neighbouring periods define the allowed start-time range.
    let minimumStart: Int16
    let maximumStart: Int16

    /// - parameter entries: every period of the alarm, by start
    init(alertEntry: AlertEntry, among entries: [AlertEntry]) {
        self.alertEntry = alertEntry
        let index = entries.firstIndex { $0.objectID == alertEntry.objectID }
        minimumStart = index.flatMap { $0 > 0 ? entries[$0 - 1].start + 1 : nil } ?? 0
        maximumStart = index.flatMap { $0 < entries.count - 1 ? entries[$0 + 1].start - 1 : nil } ?? 24 * 60 - 1
    }
}

/// Every alarm: the limits over a day, then the alarms in three groups. An alarm is switched off only inside it.
struct AlertsSettingsView: View {
    @ObservedObject var viewModel: AlertsSettingsViewModel

    let openAlertEntry: (AlertEntryEditRequest) -> Void
    let openAlertTypes: () -> Void

    /// Groups whose switched-off alarms are unfolded.
    @State private var unfolded: Set<Int> = []

    private static let low: [AlertKind] = [.verylow, .low, .predictedLow, .fastdrop]
    private static let high: [AlertKind] = [.veryhigh, .high, .predictedHigh, .persistentHigh, .fastrise]

    var body: some View {
        let sections = viewModel.sections
        List {
            Section {
                AlarmDayDiagram(lines: AlarmDayLine.lines(of: sections), current: viewModel.currentGlucose)
            }
            group(0, Texts_Alerts.groupLow, Self.low.compactMap { kind in sections.first { $0.alertKind == kind } })
            group(1, Texts_Alerts.groupHigh, Self.high.compactMap { kind in sections.first { $0.alertKind == kind } })
            group(2, Texts_Alerts.groupSensor, sections.filter { !(Self.low + Self.high).contains($0.alertKind) })
        }
        .id(viewModel.reloadToken)
        .settingsListStyle(title: Texts_Alerts.alertsScreenTitle)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: openAlertTypes) {
                    Image(systemName: "speaker.wave.2")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(Texts_AlertTypeSettingsView.alertTypesScreenTitle)
            }
        }
    }

    /// The alarms that are on, and the others in one row. A low alarm that is off keeps its own row, so that it is seen.
    @ViewBuilder private func group(_ id: Int, _ title: String, _ sections: [AlertsSettingsSection]) -> some View {
        let off = sections.filter { $0.isOff && $0.alertKind != .low && $0.alertKind != .verylow }
        let folds = off.count > 1
        let shown = folds ? sections.filter { section in !off.contains { $0.id == section.id } } : sections
        if !sections.isEmpty {
            Section(title) {
                ForEach(shown) { row($0) }
                if folds {
                    Button {
                        withAnimation { _ = unfolded.formSymmetricDifference([id]) }
                    } label: {
                        rowContent(symbol: "bell.slash", color: Color(.colorSecondary), title: String(format: Texts_Alerts.disabledCount, off.count),
                                   detail: off.map(\.alertKind.shortTitle).joined(separator: ", "), isDimmed: true,
                                   chevron: unfolded.contains(id) ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.plain)
                    if unfolded.contains(id) {
                        ForEach(off) { row($0) }
                    }
                }
            }
        }
    }

    private func row(_ section: AlertsSettingsSection) -> some View {
        Button {
            if let request = viewModel.editRequest(for: section) { openAlertEntry(request) }
        } label: {
            let isOff = section.isOff
            rowContent(symbol: isOff ? "bell.slash" : "bell", color: isOff ? Color(.colorSecondary) : Self.color(section.alertKind),
                       title: section.alertKind.shortTitle, detail: section.summary, isDimmed: isOff, chevron: "chevron.right",
                       trailing: isOff ? nil : section.entries.count > 1 ? String(format: Texts_Alerts.periodCount, section.entries.count)
                           : section.alertKind.alertUrgencyType() == .urgent ? Texts_Alerts.urgentAdjective : nil,
                       trailingColor: section.entries.count > 1 ? Color(.colorSecondary) : ConstantsAppColors.urgent)
        }
        .buttonStyle(.plain)
    }

    private func rowContent(symbol: String, color: Color, title: String, detail: String, isDimmed: Bool, chevron: String,
                            trailing: String? = nil, trailingColor: Color = .clear) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(isDimmed ? Color(.colorSecondary) : Color(.colorPrimary))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(trailingColor)
                    .lineLimit(1)
            }
            Image(systemName: chevron)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.colorTertiary))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    static func color(_ kind: AlertKind) -> Color {
        switch kind {
        case .low, .verylow, .veryhigh, .fastdrop: return ConstantsAppColors.urgent
        case .high, .persistentHigh, .fastrise: return ConstantsAppColors.warning
        default: return ConstantsAppColors.accent
        }
    }
}

/// The limit of one glucose alarm over the day, in steps.
struct AlarmDayLine: Equatable {
    struct Step: Equatable {
        /// Minutes of the day.
        let start: Int
        let end: Int
        let mgDl: Double
        let sound: Sound
    }

    enum Sound: Equatable { case on, silent, off }

    let kind: AlertKind
    let steps: [Step]

    /// The four alarms that are a line on the glucose scale and are on.
    @MainActor static func lines(of sections: [AlertsSettingsSection]) -> [AlarmDayLine] {
        [AlertKind.verylow, .low, .high, .veryhigh].compactMap { kind in
            guard let section = sections.first(where: { $0.alertKind == kind }), !section.isOff else { return nil }
            return AlarmDayLine(kind: kind, steps: steps(of: section.entries.map { entry in
                let type = entry.alertType
                return (start: Int(entry.start), mgDl: Double(entry.value), sound: !type.enabled ? .off : type.soundname == "" ? .silent : .on)
            }))
        }
    }

    /// Each period lasts until the next one; the last one lasts until midnight.
    static func steps(of periods: [(start: Int, mgDl: Double, sound: Sound)]) -> [Step] {
        periods.indices.map { index in
            let end = index + 1 < periods.count ? periods[index + 1].start : 24 * 60
            return Step(start: periods[index].start, end: end, mgDl: periods[index].mgDl, sound: periods[index].sound)
        }
    }
}

/// The day from left to right and glucose from bottom to top: where an alarm sounds and where it is quiet.
private struct AlarmDayDiagram: View {
    let lines: [AlarmDayLine]
    let current: BgReadingSnapshot?

    private let labelWidth: CGFloat = 36
    private static let day = 24.0 * 60

    private var isMgDl: Bool { UserDefaults.standard.bloodGlucoseUnitIsMgDl }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Texts_Alerts.diagramTitle)
                    .font(.headline)
                Spacer()
                Text(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Canvas { context, size in draw(context, size) }
                .frame(height: 170)
        }
        .padding(.vertical, 4)
        // The rows under it say the same in words.
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let values = lines.flatMap { $0.steps.map(\.mgDl) }
        let bottom = min(40, (values.min() ?? 70) - 12)
        let top = max(220, (values.max() ?? 180) + 40)
        let plot = CGRect(x: labelWidth, y: 0, width: size.width - labelWidth, height: size.height - 18)
        func x(_ minute: Double) -> CGFloat { plot.minX + plot.width * minute / Self.day }
        func y(_ mgDl: Double) -> CGFloat { plot.maxY - plot.height * (min(max(mgDl, bottom), top) - bottom) / (top - bottom) }
        func label(_ text: String, color: Color = Color(.colorSecondary)) -> Text { Text(text).font(.caption2).foregroundColor(color) }
        func limits(_ kind: AlertKind) -> AlarmDayLine? { lines.first { $0.kind == kind } }

        context.fill(Path(plot), with: .color(ThemeColor.ink.opacity(0.06)))

        for line in lines {
            let isLow = line.kind == .low || line.kind == .verylow
            let isUrgent = line.kind != .high
            let color = isUrgent ? ConstantsAppColors.urgent : ConstantsAppColors.warning
            for step in line.steps where step.sound != .off {
                let edge = y(step.mgDl)
                let area = CGRect(x: x(Double(step.start)), y: isLow ? edge : 0, width: x(Double(step.end)) - x(Double(step.start)),
                                  height: isLow ? plot.maxY - edge : edge)
                context.fill(Path(area), with: .color(color.opacity(step.sound == .silent ? 0.14 : 0.32)))
            }
            var path = Path()
            for step in line.steps {
                let start = CGPoint(x: x(Double(step.start)), y: y(step.mgDl))
                if step.start == line.steps.first?.start { path.move(to: start) } else { path.addLine(to: start) }
                path.addLine(to: CGPoint(x: x(Double(step.end)), y: start.y))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        }

        // Names in the bands that are tall enough to hold them.
        for line in lines where line.kind == .high || line.kind == .veryhigh {
            let above = line.kind == .high ? limits(.veryhigh) : nil
            for step in line.steps {
                let ceiling = above?.steps.first { $0.start <= step.start && $0.end > step.start }.map { y($0.mgDl) } ?? 0
                let edge = y(step.mgDl)
                let width = x(Double(step.end)) - x(Double(step.start))
                let text: String
                switch step.sound {
                case .on: text = line.kind.shortTitle
                case .silent: text = Texts_Alerts.withoutSound
                case .off: text = Texts_Common.disabled
                }
                let name = context.resolve(label(text.lowercased(), color: Color(.colorPrimary)))
                let needed = name.measure(in: size)
                guard edge - ceiling >= needed.height, width >= needed.width + 4 else { continue }
                context.draw(name, at: CGPoint(x: x(Double(step.start)) + width / 2, y: (ceiling + edge) / 2))
            }
        }
        if let high = limits(.high) ?? limits(.veryhigh), let low = limits(.low) ?? limits(.verylow) {
            let ceiling = high.steps.map { y($0.mgDl) }.max() ?? 0, floor = low.steps.map { y($0.mgDl) }.min() ?? plot.maxY
            if floor - ceiling > 16 {
                context.draw(label(Texts_Alerts.quiet), at: CGPoint(x: plot.minX + plot.width * 0.3, y: (ceiling + floor) / 2))
            }
        }

        // Limits at the side. One that would touch another moves away from it, or is left out where there is no room.
        var taken: [CGFloat] = []
        let order: [AlertKind] = [.low, .high, .verylow, .veryhigh]
        for kind in order {
            let isLow = kind == .low || kind == .verylow
            for step in limits(kind)?.steps ?? [] {
                var place = min(max(y(step.mgDl), 6), plot.maxY - 2)
                if let near = taken.first(where: { abs($0 - place) < 11 }) { place = near + (isLow ? 11 : -11) }
                guard place >= 5, place <= plot.maxY, !taken.contains(where: { abs($0 - place) < 10.5 }) else { continue }
                taken.append(place)
                context.draw(label(step.mgDl.mgDlToMmolAndToString(mgDl: isMgDl)), at: CGPoint(x: labelWidth - 5, y: place), anchor: .trailing)
            }
        }

        // Hours: the ends, and every change of a limit where there is room.
        let changes = Set(lines.flatMap { $0.steps.map(\.start) }).union([12 * 60]).subtracting([0]).sorted()
        var hours: [(minute: Int, place: CGFloat)] = [(0, plot.minX), (24 * 60, plot.maxX)]
        for minute in changes where !hours.contains(where: { abs($0.place - x(Double(minute))) < 46 }) {
            hours.append((minute, x(Double(minute))))
        }
        for hour in hours {
            let anchor: UnitPoint = hour.minute == 0 ? .bottomLeading : hour.minute == 24 * 60 ? .bottomTrailing : .bottom
            context.draw(label(hour.minute.alarmTimeText), at: CGPoint(x: hour.place, y: size.height), anchor: anchor)
        }

        let now = x(Double(Date().minutesSinceMidNightLocalTime()))
        var nowLine = Path()
        nowLine.move(to: CGPoint(x: now, y: 0))
        nowLine.addLine(to: CGPoint(x: now, y: plot.maxY))
        context.stroke(nowLine, with: .color(Color(.colorSecondary)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        if let current, current.finalValue > 0 {
            let color = GlucoseRangePalette.current().rangeColor(mgDl: current.finalValue)
            let point = CGPoint(x: now, y: y(current.finalValue))
            context.fill(Path(ellipseIn: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)), with: .color(color))
            let isRight = now > plot.midX
            context.draw(Text(String(format: Texts_Alerts.nowValue, current.finalValue.mgDlToMmolAndToString(mgDl: isMgDl))).font(.caption2.weight(.semibold)).foregroundColor(color),
                         at: CGPoint(x: point.x + (isRight ? -9 : 9), y: point.y), anchor: isRight ? .trailing : .leading)
        }
    }
}

private extension Int {
    /// A minute of the day as a time; the end of the day is 24:00 where the day starts at 00:00.
    var alarmTimeText: String {
        let midnight = 0.convertMinutesToTimeAsString()
        guard self >= 24 * 60 else { return convertMinutesToTimeAsString() }
        return midnight == "00:00" ? "24:00" : midnight
    }
}

enum AlertEntryEditorSetting: Int, CaseIterable {
    case isDisabled
    case start
    case alertType
    case value
    case triggerValue
}

@MainActor
final class AlertEntryEditorViewModel: ObservableObject {
    @Published var isDisabled: Bool
    @Published var start: Int16
    @Published var value: Int16
    @Published var triggerValue: Int16
    @Published var alertKind: Int16
    @Published var alertType: AlertType
    @Published var textEntry: SettingsTextEntryContent?
    @Published var selectionList: SettingsSelectionListContent?
    @Published var datePicker: SettingsDatePickerContent?
    @Published var confirmation: SettingsConfirmationContent?
    /// What "Test alarm" has to say back, such as why nothing is heard.
    @Published var testMessage: AlarmTestMessage?

    /// Every stored period of this alarm, by start.
    @Published private(set) var periods: [AlertEntry] = []
    /// The readings of the last days, oldest first, for `timesPast`.
    @Published private(set) var history: [(minute: Int, mgDl: Double)] = []
    /// How many days `history` covers.
    private(set) var historyDays = 0

    private(set) var minimumStart: Int16
    private(set) var maximumStart: Int16
    private(set) var mode: AlertEntryEditorMode

    private var original: AlertEntrySnapshot
    private let coreDataManager: CoreDataManager
    private let close: () -> Void
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataAlertEntries)

    init(
        mode: AlertEntryEditorMode,
        coreDataManager: CoreDataManager,
        close: @escaping () -> Void
    ) {
        // Copy the selected alarm into editable SwiftUI state. The Core Data object
        // is left untouched until Save, which keeps Cancel/back behaviour predictable.
        self.mode = mode
        self.coreDataManager = coreDataManager
        self.close = close

        switch mode {
        case let .edit(alertEntry, minimumStart, maximumStart):
            self.isDisabled = alertEntry.isDisabled
            self.start = alertEntry.start
            self.value = alertEntry.value
            self.triggerValue = alertEntry.triggerValue
            self.alertKind = alertEntry.alertkind
            self.alertType = alertEntry.alertType
            self.minimumStart = minimumStart
            self.maximumStart = maximumStart
            self.original = AlertEntrySnapshot(alertEntry)

        case let .new(alertKind, minimumStart, maximumStart):
            let defaultAlertType = AlertTypesAccessor(coreDataManager: coreDataManager).getDefaultAlertType()

            self.isDisabled = false
            self.start = minimumStart
            self.value = Int16(alertKind.defaultAlertValue())
            self.triggerValue = Int16(alertKind.defaultAlertTriggerValue())
            self.alertKind = Int16(alertKind.rawValue)
            self.alertType = defaultAlertType
            self.minimumStart = minimumStart
            self.maximumStart = maximumStart
            self.original = AlertEntrySnapshot(
                isDisabled: false,
                start: minimumStart,
                value: Int16(alertKind.defaultAlertValue()),
                triggerValue: Int16(alertKind.defaultAlertTriggerValue()),
                alertKind: Int16(alertKind.rawValue),
                alertTypeID: defaultAlertType.objectID
            )
        }
    }

    /// Shows another period of the same alarm in place of this one. Edits must have been saved or discarded before.
    func show(_ alertEntry: AlertEntry) {
        let request = AlertEntryEditRequest(alertEntry: alertEntry, among: periods)
        mode = .edit(alertEntry: alertEntry, minimumStart: request.minimumStart, maximumStart: request.maximumStart)
        minimumStart = request.minimumStart
        maximumStart = request.maximumStart
        original = AlertEntrySnapshot(alertEntry)
        isDisabled = alertEntry.isDisabled
        start = alertEntry.start
        value = alertEntry.value
        triggerValue = alertEntry.triggerValue
        alertType = alertEntry.alertType
    }

    /// Reads the periods again, also after a new one was added from here.
    func reloadPeriods() {
        periods = AlertEntriesAccessor(coreDataManager: coreDataManager)
            .getAllEntries(forAlertKind: alertKindValue, alertTypesAccessor: AlertTypesAccessor(coreDataManager: coreDataManager))
        if case let .edit(alertEntry, _, _) = mode, !alertEntry.isDeleted {
            let request = AlertEntryEditRequest(alertEntry: alertEntry, among: periods)
            minimumStart = request.minimumStart
            maximumStart = request.maximumStart
        }
    }

    /// Reads the days that `timesPast` counts. Only the low and high alarms need them.
    /// Off the main context: a sensor with a reading every minute has 20,000 of them.
    func loadHistory() async {
        guard history.isEmpty, [.low, .verylow, .high, .veryhigh].contains(alertKindValue) else { return }
        let days = 14
        let now = Date()
        let context = coreDataManager.privateManagedObjectContext
        let bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        let (readings, oldest) = await context.perform {
            let readings = bgReadingsAccessor.getBgReadings(from: now.addingTimeInterval(-Double(days) * 86_400), to: nil, on: context)
                .filter { $0.calculatedValue != 0 }
            return (readings.map { (minute: $0.timeStamp.minutesSinceMidNightLocalTime(), mgDl: $0.finalValue) }, readings.first?.timeStamp)
        }
        guard let oldest else { return }
        historyDays = min(days, max(1, Int((now.timeIntervalSince(oldest) / 86_400).rounded())))
        history = readings
    }

    /// How often the alarm would have sounded in the last days with the limit that is on the screen.
    var timesPastText: String? {
        guard !history.isEmpty, alertType.enabled,
              let times = alertKindValue.timesPast(limitMgDl: Double(value), readings: history, minutes: Int(start)..<max(Int(start) + 1, end),
                                                   isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl) else { return nil }
        return String(format: Texts_Alerts.timesPastFormat, historyDays, times)
    }

    /// The minute when the next period begins, or midnight.
    var end: Int { maximumStart == 24 * 60 - 1 ? 24 * 60 : Int(maximumStart) + 1 }

    /// One press of minus or plus.
    func step(up: Bool) {
        guard let next = alertKindValue.steppedValue(from: Int(value), up: up, isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl) else { return }
        value = Int16(next)
    }

    /// A test makes sense for an alarm that is on, with an alarm type that is enabled.
    var canTest: Bool { !isDisabled && alertType.enabled }

    /// Presents the alarm with its chosen alarm type, also before it is saved.
    func test(after delay: TimeInterval) {
        let request = AlarmTestRequest(kind: alertKindValue, alertType: alertType, delay: delay) { [weak self] outcome in
            self?.testMessage = AlarmTestMessage(outcome)
        }
        NotificationCenter.default.post(name: .testAlarmRequested, object: request)
    }

    /// Returns the rows that should be visible for the current alarm state.
    /// Disabled alarms show only the enabled switch. Trigger rows appear only where required.
    var rows: [AlertEntryEditorSetting] {
        if isDisabled {
            return [.isDisabled]
        }

        if !alertKindValue.supportsAlertSchedules() {
            return alertKindValue.needsAlertValue() ? [.isDisabled, .alertType, .value] : [.isDisabled, .alertType]
        }

        if alertKindValue.needsAlertValue() || alertType.enabled {
            if alertKindValue.needsAlertTriggerValue() {
                return AlertEntryEditorSetting.allCases
            }

            return [.isDisabled, .start, .alertType, .value]
        }

        return [.isDisabled, .start, .alertType]
    }

    /// A period that is not stored yet.
    var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    /// A period on the strip: the stored ones, with this one as it is on the screen.
    struct Segment: Identifiable {
        let id: String
        let entry: AlertEntry?
        let start: Int
        let end: Int
        let text: String
        var isCurrent: Bool { entry == nil }
    }

    var segments: [Segment] {
        func text(_ value: Int16, _ type: AlertType) -> String {
            !type.enabled ? Texts_Alerts.offShort : alertKindValue.valueText(Int(value))
        }
        var editedID: NSManagedObjectID?
        if case let .edit(alertEntry, _, _) = mode { editedID = alertEntry.objectID }
        var all: [(id: String, entry: AlertEntry?, start: Int, text: String)] = periods.filter { $0.objectID != editedID && !$0.isDeleted }
            .map { ($0.objectID.uriRepresentation().absoluteString, $0, Int($0.start), text($0.value, $0.alertType)) }
        all.append((id: "current", entry: nil, start: Int(start), text: text(value, alertType)))
        all.sort { $0.start < $1.start }
        return all.indices.map { index in
            Segment(id: all[index].id, entry: all[index].entry, start: all[index].start,
                    end: index + 1 < all.count ? all[index + 1].start : 24 * 60, text: all[index].text)
        }
    }

    /// Save is only enabled for edited alarms when something has changed.
    var canSave: Bool {
        switch mode {
        case .edit:
            return hasChanges
        case .new:
            return true
        }
    }

    /// Existing alarms can only be deleted when they are not the midnight base row
    /// and there are no unsaved edits.
    var canDelete: Bool {
        guard case .edit = mode else { return false }

        guard alertKindValue.supportsAlertSchedules() else { return false }

        return start != 0 && !hasChanges
    }

    /// Allows adding another alarm after the current one only when the current
    /// editor has no unsaved changes.
    var canAdd: Bool {
        guard case .edit = mode else { return false }

        guard alertKindValue.supportsAlertSchedules() else { return false }

        return !hasChanges && start < maximumStart
    }

    /// Event-driven alarms always have one all-day entry, so schedule add/delete controls are hidden.
    var showsScheduleActions: Bool {
        return alertKindValue.supportsAlertSchedules()
    }

    /// Writes the editor values back to Core Data or creates a new AlertEntry.
    /// Missed-reading alarms still toggle the existing UserDefaults flag used by
    /// the rest of the app.
    func save() {
        store()
        close()
    }

    /// Writes the edits and keeps the screen open.
    func store() {
        switch mode {
        case let .edit(alertEntry, _, _):
            updateAllEntriesForCurrentKindDisabledState()

            alertEntry.alertkind = alertKind
            alertEntry.alertType = alertType
            alertEntry.start = start
            alertEntry.value = value
            alertEntry.triggerValue = triggerValue
            coreDataManager.saveChanges()

            if alertEntry.alertkind == AlertKind.missedreading.rawValue {
                UserDefaults.standard.missedReadingAlertChanged = true
            } else if alertEntry.alertkind == AlertKind.notlooping.rawValue {
                UserDefaults.standard.notLoopingAlertChanged = true
            }

        case .new:
            _ = AlertEntry(
                isDisabled: isDisabled,
                value: Int(value),
                triggerValue: Int(triggerValue),
                alertKind: alertKindValue,
                start: Int(start),
                alertType: alertType,
                nsManagedObjectContext: coreDataManager.mainManagedObjectContext
            )
            coreDataManager.saveChanges()

            if alertKindValue == .notlooping {
                UserDefaults.standard.notLoopingAlertChanged = true
            }
        }
    }

    /// Shows the delete confirmation before removing an existing alarm entry.
    func requestDelete() {
        guard case let .edit(alertEntry, _, _) = mode else {
            close()
            return
        }

        confirmation = SettingsConfirmationContent(
            title: Texts_Alerts.confirmDeletionAlert,
            message: nil,
            action: { [weak self] in
                guard let self else { return }

                let deletedAlertKind = alertEntry.alertkind
                self.coreDataManager.mainManagedObjectContext.delete(alertEntry)
                self.coreDataManager.saveChanges()
                if deletedAlertKind == AlertKind.notlooping.rawValue {
                    UserDefaults.standard.notLoopingAlertChanged = true
                }
                self.close()
            },
            cancel: nil
        )
    }

    /// Creates the editor mode for adding a new alarm after the current start time.
    /// The caller pushes a second editor so the add flow slides in like the edit flow.
    func newAlertMode() -> AlertEntryEditorMode? {
        guard case .edit = mode else { return nil }

        guard let alertKind = AlertKind(rawValue: Int(alertKind)) else { return nil }

        return .new(
            alertKind: alertKind,
            minimumStart: start + 1,
            maximumStart: maximumStart
        )
    }

    /// Opens the pushed editor for rows that need extra input, such as the start
    /// time, value, trigger value or alert type.
    func select(_ setting: AlertEntryEditorSetting) {
        switch setting {
        case .isDisabled:
            break

        case .start:
            guard start != 0 else { return }

            let midnight = Date().toMidnight()
            datePicker = SettingsDatePickerContent(
                title: alertKindValue.alertTitle(),
                subtitle: Texts_Alerts.alertStart,
                mode: .time,
                date: Date(timeInterval: TimeInterval(Double(start) * 60.0), since: midnight),
                minimumDate: Date(timeInterval: TimeInterval(Double(minimumStart) * 60.0), since: midnight),
                maximumDate: Date(timeInterval: TimeInterval(Double(maximumStart) * 60.0), since: midnight),
                okTitle: Texts_Common.Ok,
                cancelTitle: Texts_Common.Cancel,
                ok: { [weak self] date in
                    self?.start = Int16(date.minutesSinceMidNightLocalTime())
                },
                cancel: nil
            )

        case .value:
            textEntry = makeValueTextEntry(
                title: alertKindValue.alertTitle(),
                message: Texts_Alerts.changeAlertValue,
                currentValue: value,
                update: { [weak self] newValue in
                    self?.value = newValue
                },
                isTriggerValue: false
            )

        case .triggerValue:
            textEntry = makeValueTextEntry(
                title: alertKindValue.alertTitle(),
                message: triggerValueText,
                currentValue: triggerValue,
                update: { [weak self] newValue in
                    self?.triggerValue = newValue
                },
                isTriggerValue: true
            )

        case .alertType:
            showAlertTypeSelection()
        }
    }

    /// Returns the localized row title for the current editor setting.
    func title(for setting: AlertEntryEditorSetting) -> String {
        switch setting {
        case .isDisabled:
            return Texts_Common.enable
        case .start:
            return Texts_Alerts.alertStart
        case .alertType:
            return Texts_Alerts.alerttype
        case .value:
            return alertKindValue == .sensorEndingSoon ? Texts_Alerts.hoursBeforeExpiry : Texts_Alerts.alertValue + alertKindValue.configurationFamilySuffix()
        case .triggerValue:
            return triggerValueText
        }
    }

    /// Returns the right-hand detail text for rows that show the current alarm value.
    func detail(for setting: AlertEntryEditorSetting) -> String? {
        switch setting {
        case .isDisabled:
            return nil
        case .start:
            return Int(start).convertMinutesToTimeAsString()
        case .alertType:
            return format(alertType: alertType)
        case .value:
            return formatted(value: value)
        case .triggerValue:
            return formatted(value: triggerValue)
        }
    }

    var alertKindValue: AlertKind {
        guard let alertKindValue = AlertKind(rawValue: Int(alertKind)) else {
            fatalError("AlertEntryEditorState could not create AlertKind from the stored value")
        }

        return alertKindValue
    }

    /// Compares the current editor state with the original alarm so toolbar buttons
    /// can apply the enable and disable rules and Back can protect unsaved edits.
    var hasChanges: Bool {
        isDisabled != original.isDisabled ||
            start != original.start ||
            value != original.value ||
            triggerValue != original.triggerValue ||
            alertKind != original.alertKind ||
            alertType.objectID != original.alertTypeID
    }

    /// Returns the correct trigger value label for fast drop and fast rise alarms.
    private var triggerValueText: String {
        switch alertKindValue {
        case .fastdrop:
            return Texts_Alerts.alertWhenBelowValue
        case .fastrise:
            return Texts_Alerts.alertWhenAboveValue
        default:
            return ""
        }
    }

    /// Applies the enabled/disabled state to all alarms of the same kind.
    /// This setting applies to the complete alarm group.
    private func updateAllEntriesForCurrentKindDisabledState() {
        let context = coreDataManager.mainManagedObjectContext
        let fetchRequest: NSFetchRequest<AlertEntry> = AlertEntry.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "alertkind = %i", alertKind)

        do {
            let entries = try context.fetch(fetchRequest)
            for entry in entries {
                entry.isDisabled = isDisabled
            }
        } catch {
            trace("in updateAllEntriesForCurrentKindDisabledState, failed to fetch AlertEntries: %{public}@", log: log, category: ConstantsLog.categoryApplicationDataAlertEntries, type: .error, error.localizedDescription)
        }
    }

    /// Builds the text editor for alarm values and trigger values.
    /// Converts glucose values to mg/dL and Dexcom voltage values to their raw 10 mV unit before
    /// storing because alert evaluation compares the native persisted units.
    private func makeValueTextEntry(
        title: String,
        message: String,
        currentValue: Int16,
        update: @escaping (Int16) -> Void,
        isTriggerValue: Bool
    ) -> SettingsTextEntryContent {
        let valueIsBg = alertKindValue.valueIsABgValue()
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let keyboardType: SettingsKeyboardType = valueIsBg && !isMgDl ? .decimalPad : .numberPad

        let displayedCurrentValue = alertKindValue.displayedAlertValue(fromStoredValue: Int(currentValue))

        return SettingsTextEntryContent(
            title: title,
            message: alertKindValue == .sensorEndingSoon ? Texts_Alerts.sensorExpiryHoursHelp : message,
            keyboardType: keyboardType,
            text: valueIsBg
                ? Double(currentValue).mgDlToMmolAndToString(mgDl: isMgDl)
                : displayedCurrentValue.description,
            placeholder: nil,
            fieldTitle: nil,
            unitText: alertKindValue.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType).toNilIfLength0(),
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            action: { [weak self] text in
                guard var newValue = text.toDouble() else { return }

                var newValueIsValid = true
                if valueIsBg {
                    newValue = newValue.mmolToMgdl(mgDl: isMgDl)
                    newValueIsValid = isTriggerValue
                        ? newValue > ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue && newValue < ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue
                        : newValue > 0.0 && newValue < ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue
                }

                guard newValue < 32767.0, newValueIsValid,
                      let storedValue = self?.alertKindValue.storedAlertValue(fromDisplayedValue: newValue),
                      storedValue < 32767 else { return }

                update(Int16(storedValue))
            },
            cancel: nil,
            validator: nil
        )
    }

    /// Opens the alert type picker and stores the selected AlertType object.
    /// Disabled alert types remain visible with their disabled marker.
    private func showAlertTypeSelection() {
        let allAlertTypes = AlertTypesAccessor(coreDataManager: coreDataManager).getAllAlertTypes()
        let names = allAlertTypes.map(format(alertType:))
        let selectedRow = names.firstIndex(of: format(alertType: alertType)) ?? 0

        selectionList = SettingsSelectionListContent(
            title: Texts_Alerts.alerttype,
            data: names,
            selectedRow: selectedRow,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            action: { [weak self] index in
                self?.alertType = allAlertTypes[index]
            },
            cancel: {},
            didSelectRow: nil
        )
    }

    /// Formats alert type names for rows and pickers, including the disabled marker
    /// used by Settings rows and pickers.
    private func format(alertType: AlertType) -> String {
        alertType.name + (alertType.enabled ? "" : ConstantsAlerts.disabledAlertSymbolStringToAppend)
    }

    var unitText: String { alertKindValue.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType) }

    /// Formats alarm values with the correct unit text and glucose unit conversion.
    private func formatted(value: Int16) -> String {
        let unitText = alertKindValue.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType)

        if !unitText.isEmpty {
            if alertKindValue.valueIsABgValue() {
                return Double(value).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl) + " " + unitText
            }

            return alertKindValue.displayedAlertValue(fromStoredValue: Int(value)).description + " " + unitText
        }

        return value.description
    }
}

enum AlertEntryEditorMode {
    case edit(alertEntry: AlertEntry, minimumStart: Int16, maximumStart: Int16)
    case new(alertKind: AlertKind, minimumStart: Int16, maximumStart: Int16)
}

private struct AlertEntrySnapshot {
    let isDisabled: Bool
    let start: Int16
    let value: Int16
    let triggerValue: Int16
    let alertKind: Int16
    // Compare the selected type itself, since different types can share a name.
    let alertTypeID: NSManagedObjectID
}

private extension AlertEntrySnapshot {
    init(_ alertEntry: AlertEntry) {
        self.init(isDisabled: alertEntry.isDisabled, start: alertEntry.start, value: alertEntry.value, triggerValue: alertEntry.triggerValue,
                  alertKind: alertEntry.alertkind, alertTypeID: alertEntry.alertType.objectID)
    }
}

/// Why a test alarm does not sound as asked.
struct AlarmTestMessage: Identifiable {
    let id = UUID()
    let text: String

    /// - parameters:
    ///     - realAlarmNote : why a real alarm would not sound although this one arrives
    init?(_ outcome: AlarmTestOutcome, realAlarmNote: String? = nil) {
        switch outcome {
        case .raised, .quietWindow:
            if let realAlarmNote {
                text = realAlarmNote
                return
            }
        case .alarmSounding: break
        }
        switch outcome {
        case .raised: return nil
        case .quietWindow: text = Texts_Alerts.testAlarmQuiet
        case .alarmSounding: text = Texts_Alerts.testAlarmSounding
        }
    }
}

struct AlertEntryEditorView: View {
    @StateObject private var viewModel: AlertEntryEditorViewModel
    @State private var showsUnsavedChanges = false
    @State private var showsTestChoices = false
    /// The period that was tapped while this one has unsaved edits.
    @State private var periodToShow: AlertEntry?
    @State private var showsPeriodQuestion = false

    let close: () -> Void

    let openNewAlert: (AlertEntryEditorMode) -> Void

    init(
        mode: AlertEntryEditorMode,
        coreDataManager: CoreDataManager,
        close: @escaping () -> Void,
        openNewAlert: @escaping (AlertEntryEditorMode) -> Void
    ) {
        // The pushed editor owns its view model so local edits survive while child
        // pickers and text-entry screens are pushed on top.
        _viewModel = StateObject(wrappedValue: AlertEntryEditorViewModel(
            mode: mode,
            coreDataManager: coreDataManager,
            close: close
        ))
        self.openNewAlert = openNewAlert
        self.close = close
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            if !viewModel.isDisabled {
                if viewModel.showsScheduleActions {
                    Section(Texts_Alerts.sectionWhen) { periodStrip }
                }
                if viewModel.rows.contains(.value) || viewModel.rows.contains(.start) {
                    Section(viewModel.showsScheduleActions
                        ? String(format: Texts_Alerts.periodFromTo, Int(viewModel.start).alarmTimeText, viewModel.end.alarmTimeText) : viewModel.title(for: .value)) {
                        if viewModel.rows.contains(.value) { valueEditor }
                        if viewModel.rows.contains(.triggerValue) { row(for: .triggerValue) }
                        // The first period always starts at midnight.
                        if viewModel.rows.contains(.start), viewModel.start != 0 { row(for: .start) }
                    }
                }
                Section {
                    row(for: .alertType)
                    if viewModel.alertType.enabled { soundRows }
                } header: {
                    Text(Texts_Alerts.sectionHow)
                } footer: {
                    if viewModel.alertType.enabled {
                        Text(Texts_Alerts.soundFooter)
                    } else {
                        Label(Texts_Alerts.typeIsOff, systemImage: "bell.slash")
                            .foregroundStyle(ConstantsAppColors.warning)
                    }
                }
            }
            if viewModel.canTest {
                Section {
                    testAlarmButton
                }
            }
        }
        .settingsListStyle(title: viewModel.isNew ? Texts_Alerts.addPeriod : Texts_Alerts.editAlertScreenTitle, titleDisplayMode: .inline)
        .onAppear {
            viewModel.reloadPeriods()
        }
        .task { await viewModel.loadHistory() }
        // Only replace Back while the draft differs from the original. Hiding the native
        // button also prevents a swipe or its history menu from silently discarding edits.
        // Child pickers keep their normal navigation and return to this same draft.
        .navigationBarBackButtonHidden(viewModel.hasChanges)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(Texts_Common.save, action: viewModel.save)
                    .tint(ConstantsAppColors.toolbarAction)
                    .disabled(!viewModel.canSave)
            }

            ToolbarItemGroup(placement: .navigationBarLeading) {
                if viewModel.hasChanges {
                    Button {
                        showsUnsavedChanges = true
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(Texts_Common.back)
                    // Specify both alert buttons explicitly so SwiftUI does not add Cancel
                    // alongside the destructive action. Keep this separate from the delete alert.
                    .alert(isPresented: $showsUnsavedChanges) {
                        Alert(
                            title: Text(Texts_Common.unsavedChanges),
                            primaryButton: .default(Text(Texts_Common.save), action: viewModel.save),
                            secondaryButton: .destructive(Text(Texts_Common.discardChanges), action: close)
                        )
                    }
                }

            }
        }
        .settingsPushPresentation(
            textEntry: $viewModel.textEntry,
            selectionList: $viewModel.selectionList,
            datePicker: $viewModel.datePicker
        )
        .alert(item: $viewModel.confirmation) { confirmation in
            Alert(
                title: Text(confirmation.title ?? ""),
                message: confirmation.message.map { Text($0) },
                primaryButton: .destructive(Text(Texts_Common.delete), action: confirmation.action),
                secondaryButton: .cancel(Text(Texts_Common.Cancel)) {
                    confirmation.cancel?()
                }
            )
        }
    }

    /// The name and the switch of the whole alarm.
    private var header: some View {
        Toggle(isOn: Binding(get: { !viewModel.isDisabled }, set: { viewModel.isDisabled = !$0 })) {
            Text(viewModel.alertKindValue.shortTitle)
                .font(.title.weight(.bold))
                .foregroundStyle(Color(.colorPrimary))
        }
        .tint(.green)
        .accessibilityHint(viewModel.alertKindValue.configurationTitle())
    }

    /// The day as a strip of periods; a tap shows another one.
    private var periodStrip: some View {
        let segments = viewModel.segments
        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geometry in
                let gap: CGFloat = 3
                let widths = Self.widths(of: segments.map { $0.end - $0.start }, total: geometry.size.width - gap * CGFloat(segments.count - 1))
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        Button {
                            open(segment.entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(segment.text)
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(segment.isCurrent ? Color(.systemBackground) : Color(.colorPrimary))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                                    .background(Self.stripColor(viewModel.alertKindValue).opacity(segment.isCurrent ? 1 : 0.28),
                                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(segment.isCurrent ? Color(.colorPrimary) : .clear, lineWidth: 2))
                                HStack(spacing: 0) {
                                    Text(segment.start.alarmTimeText)
                                    if index == segments.count - 1 {
                                        Spacer(minLength: 2)
                                        Text(segment.end.alarmTimeText)
                                    }
                                }
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(Color(.colorSecondary))
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: widths[index])
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(segment.start.alarmTimeText)–\(segment.end.alarmTimeText), \(segment.text)")
                        .accessibilityAddTraits(segment.isCurrent ? .isSelected : [])
                    }
                }
            }
            .frame(height: 60)

            if !viewModel.isNew {
                HStack {
                    Button {
                        if let mode = viewModel.newAlertMode() { openNewAlert(mode) }
                    } label: {
                        Label(Texts_Alerts.addPeriod, systemImage: "plus")
                    }
                    .disabled(!viewModel.canAdd)
                    Spacer()
                    // The first period covers the time before any other, so it stays.
                    if viewModel.start != 0 {
                        Button(Texts_Alerts.deletePeriod, role: .destructive, action: viewModel.requestDelete)
                            .tint(ConstantsAppColors.toolbarDestructiveAction)
                            .disabled(!viewModel.canDelete)
                    }
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog(Texts_Common.unsavedChanges, isPresented: $showsPeriodQuestion, titleVisibility: .visible, presenting: periodToShow) { entry in
            Button(Texts_Common.save) {
                viewModel.store()
                viewModel.reloadPeriods()
                viewModel.show(entry)
            }
            Button(Texts_Common.discardChanges, role: .destructive) { viewModel.show(entry) }
            Button(Texts_Common.Cancel, role: .cancel) {}
        }
    }

    private func open(_ entry: AlertEntry?) {
        guard let entry else { return }
        if viewModel.hasChanges || viewModel.isNew {
            periodToShow = entry
            showsPeriodQuestion = true
        } else {
            withAnimation { viewModel.show(entry) }
        }
    }

    /// Widths by duration, none too narrow to read and to hit.
    static func widths(of minutes: [Int], total: CGFloat) -> [CGFloat] {
        let least = min(44, total / CGFloat(max(1, minutes.count)))
        let extra = max(0, total - least * CGFloat(minutes.count))
        let sum = CGFloat(max(1, minutes.reduce(0, +)))
        return minutes.map { least + extra * CGFloat($0) / sum }
    }

    private static func stripColor(_ kind: AlertKind) -> Color { AlertsSettingsView.color(kind) }

    /// The limit with minus and plus; a tap on the number opens the keyboard.
    private var valueEditor: some View {
        let kind = viewModel.alertKindValue
        return VStack(spacing: 6) {
            Text(caption(of: kind))
                .font(.subheadline)
                .foregroundStyle(Color(.colorSecondary))
            HStack {
                stepButton("minus", up: false)
                Spacer(minLength: 4)
                Button { viewModel.select(.value) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(kind.valueText(Int(viewModel.value)))
                            .font(.system(size: 52, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Self.stripColor(kind))
                            .contentTransition(.numericText())
                        if !viewModel.unitText.isEmpty {
                            Text(viewModel.unitText)
                                .font(.subheadline)
                                .foregroundStyle(Color(.colorSecondary))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Texts_Alerts.changeAlertValue)
                Spacer(minLength: 4)
                stepButton("plus", up: true)
            }
            if let text = viewModel.timesPastText {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorPrimary))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func caption(of kind: AlertKind) -> String {
        switch kind {
        case .low, .verylow: return Texts_Alerts.soundsWhenBelow
        case .high, .veryhigh: return Texts_Alerts.soundsWhenAbove
        default: return kind.conditionText(value: Int(viewModel.value), triggerValue: Int(viewModel.triggerValue)) ?? viewModel.title(for: .value)
        }
    }

    private func stepButton(_ symbol: String, up: Bool) -> some View {
        Button { viewModel.step(up: up) } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
                .frame(width: 48, height: 48)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(up ? Texts_Alerts.raiseLimit : Texts_Alerts.lowerLimit)
    }

    /// What the chosen alarm type does, to read only.
    @ViewBuilder private var soundRows: some View {
        let type = viewModel.alertType
        let sound = type.soundname.map { $0.isEmpty ? Texts_AlertTypeSettingsView.alertTypeNoSound : $0 } ?? Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound
        let parts = [sound, type.soundname != "" && type.repeatSound ? Texts_Alerts.soundRepeats : nil, type.vibrate ? Texts_Alerts.soundVibrates : nil].compactMap { $0 }
        LabeledContent(Texts_Alerts.soundAndVibration, value: parts.joined(separator: ", "))
        LabeledContent(Texts_Alerts.inSilentMode) {
            let kind = viewModel.alertKindValue
            let isHeard = (type.overridemute && type.soundname != "")
                || (SystemAlarmPolicy.kinds.contains(kind) && SystemAlarmPolicy.isEnabled(kind) && AlarmKitCenter.authorization == .authorized)
            Text(isHeard ? Texts_Alerts.isHeard : Texts_Alerts.isNotHeard)
                .foregroundStyle(isHeard ? Color(.colorSecondary) : ConstantsAppColors.warning)
        }
    }

    private var testAlarmButton: some View {
        Button { showsTestChoices = true } label: {
            Label(Texts_Alerts.testAlarm, systemImage: "speaker.wave.2")
                .frame(maxWidth: .infinity)
        }
            .confirmationDialog(Texts_Alerts.testAlarm, isPresented: $showsTestChoices, titleVisibility: .visible) {
                Button(Texts_Alerts.testAlarmNow) { viewModel.test(after: 0) }
                Button(Texts_Alerts.testAlarmDelayed) { viewModel.test(after: AlarmTestPolicy.delaySeconds) }
                Button(Texts_Common.Cancel, role: .cancel) {}
            }
            .alert(item: $viewModel.testMessage) { message in
                Alert(title: Text(Texts_Alerts.testAlarm), message: Text(message.text), dismissButton: .default(Text(Texts_Common.Ok)))
            }
    }

    /// Builds the SwiftUI row for each alarm editor setting.
    /// The rows open the pushed shared Settings editors.
    @ViewBuilder
    private func row(for setting: AlertEntryEditorSetting) -> some View {
        switch setting {
        case .isDisabled:
            EmptyView()

        case .start:
            SettingsStaticRowView(
                title: viewModel.title(for: setting),
                detail: viewModel.detail(for: setting),
                isEnabled: viewModel.start != 0,
                showsDisclosure: viewModel.start != 0,
                action: { viewModel.select(setting) }
            )

        case .alertType, .value, .triggerValue:
            SettingsStaticRowView(
                title: viewModel.title(for: setting),
                detail: viewModel.detail(for: setting),
                isEnabled: true,
                showsDisclosure: true,
                action: { viewModel.select(setting) }
            )
        }
    }
}

// MARK: - Reliability check

/// Reads the settings the reliability check judges and keeps the summary for the row in Alerts and notifications
/// (`AlarmReliabilityEvaluator` holds the rules). It runs when the screen opens and every time the app becomes active.
@MainActor
enum AlarmReliabilityProbe {
    /// Whether this phone reads a Bluetooth sensor itself, and whether its Bluetooth is off. The root coordinator sets it.
    static var bluetoothStatusProvider: @MainActor () -> (usesBluetoothSensor: Bool, poweredOff: Bool) = { (false, false) }

    /// Whether a real urgent low could sound now, nil before the alarms are loaded. The root coordinator sets it.
    static var urgentLowProvider: @MainActor () -> UrgentLowAlarmState? = { nil }

    private static var observer: NSObjectProtocol?
    private static var lastTracedSignature: String?
    private static let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)

    /// Checks now, and again every time the app becomes active.
    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await AlarmReliabilityProbe.refresh() }
        }
        Task { @MainActor in await AlarmReliabilityProbe.refresh() }
    }

    static func collectInputs() async -> AlarmReliabilityInputs {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let bluetooth = bluetoothStatusProvider()
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = settings.authorizationStatus
        inputs.alert = settings.alertSetting
        inputs.lockScreen = settings.lockScreenSetting
        inputs.sound = settings.soundSetting
        inputs.timeSensitive = settings.timeSensitiveSetting
        inputs.scheduledDelivery = settings.scheduledDeliverySetting
        inputs.backgroundRefresh = UIApplication.shared.backgroundRefreshStatus
        inputs.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        inputs.bluetoothAuthorization = CBCentralManager.authorization
        inputs.usesBluetoothSensor = bluetooth.usesBluetoothSensor
        inputs.bluetoothPoweredOff = bluetooth.poweredOff
        inputs.interruptionPolicy = AlarmInterruptionPolicy.current
        inputs.systemAlarmAuthorization = AlarmKitCenter.authorization
        inputs.wantsSystemAlarms = SystemAlarmPolicy.kinds.contains { SystemAlarmPolicy.isEnabled($0) }
        readAlarmState(into: &inputs)
        return inputs
    }

    /// What the app itself keeps silent now.
    static func readAlarmState(into inputs: inout AlarmReliabilityInputs) {
        inputs.urgentLow = urgentLowProvider()
        inputs.quietWindowUntil = ExperimentalQuietWindow.until()
        inputs.quietWindowLowMinutes = ExperimentalQuietWindow.breakthroughMinutes()
        inputs.snoozeAllUntil = UserDefaults.standard.snoozeAllAlertsUntilDate
        inputs.now = Date()
    }

    @discardableResult
    static func refresh() async -> (inputs: AlarmReliabilityInputs, items: [AlarmReliabilityItem]) {
        let inputs = await collectInputs()
        let items = AlarmReliabilityEvaluator.items(inputs)
        publish(items)
        return (inputs, items)
    }

    /// Keeps the summary for the settings row and puts a change of the findings that need attention into the trace file.
    static func publish(_ items: [AlarmReliabilityItem]) {
        AlarmReliabilityCache.shared.lastSummary = AlarmReliabilityEvaluator.summary(of: items)
        let signature = items.filter { $0.needsAttention }.map { $0.id.rawValue + ":" + String($0.status.rawValue) }.joined(separator: ",")
        guard signature != lastTracedSignature else { return }
        lastTracedSignature = signature
        trace("in AlarmReliabilityProbe, findings that need attention: %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, signature.isEmpty ? "none" : signature)
    }
}

final class AlarmReliabilityViewModel: ObservableObject {
    @Published private(set) var items: [AlarmReliabilityItem] = []
    @Published private(set) var loaded = false
    @Published private(set) var policy = AlarmInterruptionPolicy.current
    /// Unsupported before iOS 26, which hides the section.
    @Published private(set) var systemAlarmAuthorization = SystemAlarmAuthorization.unsupported
    @Published private(set) var systemAlarmKinds = Set(SystemAlarmPolicy.kinds.filter { SystemAlarmPolicy.isEnabled($0) })
    /// Why the test alarm will not sound as asked, or what to do until it comes.
    @Published var testMessage: AlarmTestMessage?
    @Published private(set) var testIsPending = false
    /// Why a real urgent low would not sound now, while the test does.
    @Published private(set) var realAlarmNote: String?
    private var inputs = AlarmReliabilityInputs()

    /// An urgent low arrives as a real one does: notification, sound, and the system alarm where that is switched on.
    @MainActor func testAlarm() {
        let delay = AlarmTestPolicy.reliabilityDelaySeconds
        AlarmReliabilityProbe.readAlarmState(into: &inputs)
        let note = AlarmReliabilityEvaluator.testNote(inputs)
        realAlarmNote = note
        let request = AlarmTestRequest(kind: .verylow, alertType: nil, delay: delay) { [weak self] outcome in
            self?.testMessage = AlarmTestMessage(outcome, realAlarmNote: note)
            guard outcome != .alarmSounding else { return }
            self?.testIsPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.testIsPending = false }
        }
        NotificationCenter.default.post(name: .testAlarmRequested, object: request)
    }

    @MainActor func refresh() async {
        let result = await AlarmReliabilityProbe.refresh()
        inputs = result.inputs
        policy = result.inputs.interruptionPolicy
        systemAlarmAuthorization = result.inputs.systemAlarmAuthorization
        realAlarmNote = AlarmReliabilityEvaluator.testNote(result.inputs)
        items = AlarmReliabilityEvaluator.sortedBySeverity(result.items)
        loaded = true
    }

    /// Stores the choice and judges the settings already read again, so the screen answers at once.
    @MainActor func choose(_ newPolicy: AlarmInterruptionPolicy) {
        AlarmInterruptionPolicy.current = newPolicy
        policy = newPolicy
        inputs.interruptionPolicy = newPolicy
        let fresh = AlarmReliabilityEvaluator.items(inputs)
        AlarmReliabilityProbe.publish(fresh)
        items = AlarmReliabilityEvaluator.sortedBySeverity(fresh)
    }

    /// Switches an alarm that rings through Silent mode, asking for the permission the first time.
    @MainActor func setSystemAlarm(_ kind: AlertKind, enabled: Bool) {
        SystemAlarmPolicy.setEnabled(enabled, for: kind)
        if enabled {
            systemAlarmKinds.insert(kind)
        } else {
            systemAlarmKinds.remove(kind)
            AlarmKitCenter.shared.cancel(kind)
        }
        Task { @MainActor in
            if enabled { await AlarmKitCenter.requestAuthorization() }
            await self.applySystemAlarms()
        }
    }

    /// Plans the missed reading alarm again with the new choice (`AlertManager` observes the flag); an urgent low rings
    /// with the next reading that raises it.
    @MainActor private func applySystemAlarms() async {
        UserDefaults.standard.missedReadingAlertChanged = true
        await refresh()
    }

    @MainActor func testSystemAlarm() {
        AlarmKitCenter.shared.scheduleTest(after: 15, title: AlarmReliabilityTexts.text("silent.testTitle", "Test alarm"))
    }

    @MainActor func perform(_ action: AlarmReliabilityAction) {
        switch action {
        case .requestNotificationPermission:
            Task { @MainActor in
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                await self.refresh()
            }
        case .requestSystemAlarmPermission:
            Task { @MainActor in
                await AlarmKitCenter.requestAuthorization()
                await self.applySystemAlarms()
            }
        case .openNotificationSettings:
            open(UIApplication.openNotificationSettingsURLString)
        case .openAppSettings:
            open(UIApplication.openSettingsURLString)
        }
    }

    @MainActor private func open(_ address: String) {
        guard let url = URL(string: address) else { return }
        UIApplication.shared.open(url)
    }
}

/// Settings > Alerts and notifications > Reliability check: what iOS lets an alarm do, and what to change when it
/// would not reach the person (JugglucoNG `CgmReadiness`), and how far the alarms may break through a Focus.
struct AlarmReliabilityView: View {
    @StateObject private var model = AlarmReliabilityViewModel()
    @State private var showsReady = false

    private var attentionItems: [AlarmReliabilityItem] { model.items.filter { $0.needsAttention } }
    private var tipItems: [AlarmReliabilityItem] { model.items.filter { $0.status == .info } }
    private var readyItems: [AlarmReliabilityItem] { model.items.filter { $0.status == .ready } }

    var body: some View {
        Form {
            Section {
                hero
            }
            if !attentionItems.isEmpty {
                Section(header: fixHeader) {
                    ForEach(Array(attentionItems.enumerated()), id: \.element.id) { index, item in
                        fixRow(item, number: index + 1)
                    }
                }
            }
            if model.loaded {
                Section {
                    if !readyItems.isEmpty {
                        DisclosureGroup(isExpanded: $showsReady) {
                            ForEach(readyItems) { item in itemRow(item) }
                        } label: {
                            summaryRow(symbol: "checkmark.circle.fill", color: ConstantsAppColors.normal,
                                       title: String(format: attentionItems.isEmpty
                                                     ? AlarmReliabilityTexts.text("ready.all", "All checks in order: %d")
                                                     : AlarmReliabilityTexts.text("ready.others", "Other checks in order: %d"), readyItems.count),
                                       detail: readyItems.map { $0.title }.joined(separator: ", "))
                        }
                    }
                    ForEach(tipItems) { item in
                        DisclosureGroup {
                            itemDetail(item)
                        } label: {
                            summaryRow(symbol: symbol(for: item.status), color: color(for: item.status), title: item.title,
                                       detail: shortDetail(of: item))
                        }
                    }
                }
                Section(footer: testFooter) {
                    Button { model.testAlarm() } label: {
                        Label(AlarmReliabilityTexts.text("test.title", "Real test in 15 seconds"), systemImage: "bell.badge")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(model.testIsPending)
                }
            }
            if model.systemAlarmAuthorization != .unsupported {
                Section(header: Text(AlarmReliabilityTexts.text("silent.header", "Ring through Silent mode")),
                        footer: Text(AlarmReliabilityTexts.text("silent.footer", "These ring like a Clock alarm, even in Silent mode or during a Focus."))) {
                    ForEach(SystemAlarmPolicy.kinds, id: \.rawValue) { kind in
                        Toggle(kind.alertTitle(), isOn: Binding(get: { model.systemAlarmKinds.contains(kind) },
                                                              set: { model.setSystemAlarm(kind, enabled: $0) }))
                    }
                    if model.systemAlarmAuthorization == .authorized {
                        Button(AlarmReliabilityTexts.text("silent.test", "Test in 15 seconds")) { model.testSystemAlarm() }
                    }
                }
            }
            Section(header: Text(AlarmReliabilityTexts.text("priority.header", "Alarm priority")),
                    footer: Text(AlarmReliabilityTexts.text("priority.footer", "Time-sensitive alarms break through a Focus and the notification summary, so a low at night reaches you. This is not a Critical Alert: you can still switch Time Sensitive Notifications off for the app in the system settings, and this screen shows when you have. Lows and urgent alarms means a low, urgent low, urgent high, fast drop, predicted low, missed readings and a failed sensor."))) {
                Picker(AlarmReliabilityTexts.text("priority.title", "Break through a Focus"), selection: Binding(get: { model.policy }, set: { model.choose($0) })) {
                    ForEach(AlarmInterruptionPolicy.allCases, id: \.self) { policy in
                        Text(AlarmReliabilityTexts.priorityName(policy)).tag(policy)
                    }
                }
            }
        }
        .navigationTitle(AlarmReliabilityTexts.text("title", "Reliability check"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(AlarmReliabilityTexts.text("refresh", "Check again"))
            }
        }
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .alert(item: $model.testMessage) { message in
            Alert(title: Text(Texts_Alerts.testAlarm), message: Text(message.text), dismissButton: .default(Text(Texts_Common.Ok)))
        }
    }

    private var hero: some View {
        let leading = AlarmReliabilityEvaluator.leadingItem(of: model.items)
        let tint = leading.map { color(for: $0.status) } ?? ConstantsAppColors.normal
        return VStack(alignment: .leading, spacing: 14) {
            if model.loaded {
                VStack(alignment: .leading, spacing: 3) {
                    Text(leading.map { AlarmReliabilityEvaluator.headline(for: $0) } ?? AlarmReliabilityTexts.text("headline.clear", "No obstacles found"))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(tint)
                    Text(leading == nil
                         ? String(format: AlarmReliabilityTexts.text("headline.clearDetail", "Checked just now, in order: %d"), readyItems.count)
                         : String(format: AlarmReliabilityTexts.text("headline.count", "Need attention: %1$d of %2$d"), attentionItems.count, attentionItems.count + readyItems.count))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                AlarmPathView(nodes: AlarmReliabilityEvaluator.path(of: model.items))
                Text(model.items.contains { $0.id == .silentMode && $0.status == .info }
                     ? AlarmReliabilityTexts.text("path.noteSilent", "iOS does not tell the app which Focus is on, or whether Silent mode is on.")
                     : AlarmReliabilityTexts.text("path.note", "iOS does not tell the app which Focus is on."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(AlarmReliabilityTexts.text("hero.checking", "Checking"))
                        .font(.headline)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// What the person looks up themselves, since iOS does not tell the app.
    private func shortDetail(of item: AlarmReliabilityItem) -> String? {
        switch item.id {
        case .focus: return AlarmReliabilityTexts.text("focus.short", "Look yourself: iOS does not say which one is on")
        case .silentMode: return AlarmReliabilityTexts.text("silentMode.short", "Look yourself: iOS does not say whether it is on")
        default: return nil
        }
    }

    /// What the test does, and why a real alarm would stay silent when it would.
    private var testFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note = model.realAlarmNote {
                Text(note)
                    .foregroundStyle(ConstantsAppColors.caution)
            }
            Text(AlarmReliabilityTexts.text("test.footer", "A test alarm for an urgent low arrives as a real one does. Lock the phone and wait."))
        }
    }

    private var fixHeader: some View {
        HStack {
            Text(AlarmReliabilityTexts.text("fix.header", "What to fix"))
            Spacer()
            Text(attentionItems.count.formatted())
        }
    }

    /// One step: what to do, what it changes, and the button that leads there.
    private func fixRow(_ item: AlarmReliabilityItem, number: Int) -> some View {
        let fix = AlarmReliabilityEvaluator.fix(for: item)
        return HStack(alignment: .top, spacing: 12) {
            Text(number.formatted())
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.white)
                .frame(width: 26, height: 26)
                .background(color(for: item.status), in: Circle())
                .accessibilityLabel(statusName(item.status))
            VStack(alignment: .leading, spacing: 4) {
                Text(fix?.title ?? item.title)
                    .font(.headline)
                Text(fix?.reason ?? item.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let action = item.action {
                    Button(actionTitle(action)) { model.perform(action) }
                        .buttonStyle(.borderless)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func summaryRow(symbol: String, color: Color, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(ConstantsAppColors.primaryText)
    }

    private func itemDetail(_ item: AlarmReliabilityItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let action = item.action {
                Button(actionTitle(action)) { model.perform(action) }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func itemRow(_ item: AlarmReliabilityItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol(for: item.status))
                .font(.title3)
                .foregroundStyle(color(for: item.status))
                .frame(width: 28)
                .accessibilityLabel(statusName(item.status))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                Text(item.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let action = item.action {
                    Button(actionTitle(action)) { model.perform(action) }
                        .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func symbol(for status: AlarmReliabilityStatus) -> String {
        switch status {
        case .ready: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }

    private func color(for status: AlarmReliabilityStatus) -> Color {
        switch status {
        case .ready: return ConstantsAppColors.normal
        case .info: return ConstantsAppColors.accent
        case .warning: return ConstantsAppColors.caution
        case .critical: return ConstantsAppColors.urgent
        }
    }

    private func statusName(_ status: AlarmReliabilityStatus) -> String {
        switch status {
        case .ready: return AlarmReliabilityTexts.text("status.ready", "In order")
        case .info: return AlarmReliabilityTexts.text("status.info", "Good to know")
        case .warning: return AlarmReliabilityTexts.text("status.warning", "Warning")
        case .critical: return AlarmReliabilityTexts.text("status.critical", "Problem")
        }
    }

    private func actionTitle(_ action: AlarmReliabilityAction) -> String {
        switch action {
        case .requestNotificationPermission, .requestSystemAlarmPermission: return AlarmReliabilityTexts.text("action.allow", "Allow")
        case .openNotificationSettings, .openAppSettings: return AlarmReliabilityTexts.text("action.openSettings", "Open in iPhone Settings")
        }
    }
}

/// The way of an alarm, part by part, so that the place where it stops is seen at once.
private struct AlarmPathView: View {
    let nodes: [AlarmPathNode]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(nodes) { node in
                VStack(spacing: 5) {
                    Image(systemName: symbol(node.stage))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(color(node.state))
                        .frame(width: 40, height: 40)
                        .background(color(node.state).opacity(0.18), in: Circle())
                        .overlay {
                            if node.state == .blocked || node.state == .warning {
                                Circle().strokeBorder(color(node.state), lineWidth: 2)
                            }
                        }
                    Text(name(node.stage))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ConstantsAppColors.primaryText)
                    Text(stateName(node.state))
                        .font(.caption2)
                        .foregroundStyle(node.state == .blocked || node.state == .warning ? color(node.state) : ConstantsAppColors.secondaryText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    if node.id != nodes.first?.id {
                        connector(to: node)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The line from the part before: it ends where the alarm stops. It lies in the gap between two circles.
    private func connector(to node: AlarmPathNode) -> some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: -geometry.size.width / 2 + 24, y: 20))
                path.addLine(to: CGPoint(x: geometry.size.width / 2 - 24, y: 20))
            }
            .stroke(color(node.state), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: node.state == .clear || node.state == .unknown ? [] : [2, 4]))
        }
        .accessibilityHidden(true)
    }

    private func symbol(_ stage: AlarmPathStage) -> String {
        switch stage {
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .phone: return "iphone"
        case .notifications: return "bell.fill"
        case .focus: return "moon.fill"
        case .sound: return "speaker.wave.2.fill"
        }
    }

    private func name(_ stage: AlarmPathStage) -> String {
        switch stage {
        case .bluetooth: return AlarmReliabilityTexts.text("path.bluetooth", "Sensor")
        case .phone: return AlarmReliabilityTexts.text("path.phone", "Phone")
        case .notifications: return AlarmReliabilityTexts.text("path.notifications", "Alerts")
        case .focus: return AlarmReliabilityTexts.text("path.focus", "Focus")
        case .sound: return AlarmReliabilityTexts.text("path.sound", "Sound")
        }
    }

    private func color(_ state: AlarmPathState) -> Color {
        switch state {
        case .clear: return ConstantsAppColors.normal
        case .unknown: return ConstantsAppColors.accent
        case .warning: return ConstantsAppColors.caution
        case .blocked: return ConstantsAppColors.urgent
        case .unreached: return ConstantsAppColors.disabledText
        }
    }

    private func stateName(_ state: AlarmPathState) -> String {
        switch state {
        case .clear: return AlarmReliabilityTexts.text("path.clear", "in order")
        case .unknown: return AlarmReliabilityTexts.text("path.unknown", "look yourself")
        case .warning: return AlarmReliabilityTexts.text("path.warning", "may fail")
        case .blocked: return AlarmReliabilityTexts.text("path.blocked", "stops here")
        case .unreached: return AlarmReliabilityTexts.text("path.unreached", "not reached")
        }
    }
}

/// The row of Alerts and notifications that opens the reliability check.
struct AlarmReliabilitySettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: AlarmReliabilityTexts.text("title", "Reliability check"),
                       introduction: { AlarmReliabilityTexts.text("introduction", "Checks the iOS settings that decide whether an alarm reaches you: notifications, Focus, the notification summary, Bluetooth and background activity.") },
                       providers: { [AlarmReliabilitySettingsProvider()] })
    }

    /// Shown on the Alerts and notifications row: how many findings need attention, from the last check.
    static func summary() -> String? {
        guard let summary = AlarmReliabilityCache.shared.lastSummary, summary.attention > 0 else { return nil }
        return String(summary.attention)
    }

    /// The dot beside it: red for a problem, orange for a warning, green when the last check found nothing.
    static func indicator() -> SettingsIndicator? {
        guard let summary = AlarmReliabilityCache.shared.lastSummary else { return nil }
        if summary.critical > 0 { return SettingsIndicator(color: ConstantsAppColors.urgent) }
        if summary.warning > 0 { return SettingsIndicator(color: ConstantsAppColors.caution) }
        return SettingsIndicator(color: ConstantsAppColors.normal)
    }

    private static func rowValue() -> String {
        guard let summary = AlarmReliabilityCache.shared.lastSummary else { return "" }
        return summary.attention == 0 ? AlarmReliabilityTexts.text("ok", "OK") : String(summary.attention)
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        AlarmReliabilityTexts.text("footer", "iOS does not let an app read which Focus is on or switch a notification setting for you, so this screen only tells you what to change.")
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "alarmReliability.check", title: AlarmReliabilityTexts.text("title", "Reliability check"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                AlarmReliabilityView()
                            } label: {
                                LabeledContent(AlarmReliabilityTexts.text("title", "Reliability check"),
                                               value: AlarmReliabilitySettingsProvider.rowValue())
                            })
                        }))
        ]
    }

    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { nil }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { true }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}
