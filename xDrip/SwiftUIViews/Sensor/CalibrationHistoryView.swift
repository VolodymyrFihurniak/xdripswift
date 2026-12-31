//
//  CalibrationHistoryView.swift
//  xdrip
//
//  Created by Paul Plant on 27/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI

/// What the history screen needs to delete calibrations. The application coordinator provides it.
struct CalibrationDeletionActions {
    /// True while the active sensor's calibrations are applied by the app itself, so deleting one changes the readings.
    let isAvailable: () -> Bool
    /// Deletes the calibrations with these ids and recalculates the readings they influenced; nil deletes every
    /// calibration of the active sensor (the list shows only the last days, older rows would stay otherwise).
    /// - returns: nil when it worked, otherwise the message to show
    let delete: (Set<String>?) -> String?
    /// The calibration data screen: the table and fit graph of the points, and switching them off or changing them.
    var data: CalibrationDataActions = .unavailable

    /// Deletion switched off, for screens that only show the list.
    static let unavailable = CalibrationDeletionActions(isAvailable: { false }, delete: { _ in nil })
}

/// Shows the current calibration and previous calibrations for the active sensor and, where the app applies
/// the calibrations itself, deletes them (swipe a row, or all of them at the bottom).
struct CalibrationHistoryView: View {
    let isMgDl: Bool
    let deletion: CalibrationDeletionActions
    /// Called after a deletion, so the sensor screen behind this one shows the new "Last" calibration.
    let onChanged: () -> Void

    @State private var currentCalibration: SensorManagementCalibrationDisplay?
    @State private var calibrationHistory: [SensorManagementCalibrationDisplay]
    @State private var pendingDeletion: PendingCalibrationDeletion?
    @State private var failureMessage: CalibrationDeletionMessage?

    init(
        currentCalibration: SensorManagementCalibrationDisplay?,
        calibrationHistory: [SensorManagementCalibrationDisplay],
        isMgDl: Bool,
        deletion: CalibrationDeletionActions = .unavailable,
        onChanged: @escaping () -> Void = {}
    ) {
        _currentCalibration = State(initialValue: currentCalibration)
        _calibrationHistory = State(initialValue: calibrationHistory)
        self.isMgDl = isMgDl
        self.deletion = deletion
        self.onChanged = onChanged
    }

    private var canDelete: Bool { deletion.isAvailable() }

    private var allCalibrationIDs: Set<String> {
        var ids = Set(calibrationHistory.map { $0.id })
        if let currentCalibration {
            ids.insert(currentCalibration.id)
        }
        return ids
    }

    var body: some View {
        List {
            if let currentCalibration {
                Section(header: Text(Texts_HomeView.sensorManagementCurrentCalibrationTitle)) {
                    calibrationSummaryView(calibration: currentCalibration, isHistoric: false)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            deleteSwipeButton(for: currentCalibration)
                        }
                }
            }

            if !calibrationHistory.isEmpty {
                Section(header: Text(Texts_HomeView.sensorManagementHistoryTitle)) {
                    ForEach(calibrationHistory, id: \.id) { calibration in
                        calibrationSummaryView(calibration: calibration, isHistoric: !calibration.isValid)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                deleteSwipeButton(for: calibration)
                            }
                    }
                }
            }

            if canDelete, !allCalibrationIDs.isEmpty {
                Section(footer: Text(Texts_HomeView.sensorManagementDeleteCalibrationsFooter)) {
                    Button(role: .destructive) {
                        pendingDeletion = .all
                    } label: {
                        Text(Texts_HomeView.sensorManagementDeleteAllCalibrations)
                    }
                }
            }
        }
        .navigationTitle(Texts_HomeView.sensorManagementHistoryTitle)
        .confirmationDialog(
            Texts_HomeView.sensorManagementDeleteCalibration,
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { pending in
            Button(role: .destructive) {
                delete(pending)
            } label: {
                Text(pending.isAll
                     ? Texts_HomeView.sensorManagementDeleteAllCalibrations
                     : Texts_HomeView.sensorManagementDeleteCalibration)
            }
        } message: { pending in
            Text(pending.isAll
                 ? Texts_HomeView.sensorManagementDeleteAllCalibrationsMessage
                 : Texts_HomeView.sensorManagementDeleteCalibrationMessage)
        }
        .alert(item: $failureMessage) { message in
            Alert(
                title: Text(Texts_Common.warning),
                message: Text(message.text),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
    }

    @ViewBuilder
    private func deleteSwipeButton(for calibration: SensorManagementCalibrationDisplay) -> some View {
        if canDelete {
            Button(role: .destructive) {
                pendingDeletion = .single(calibration.id)
            } label: {
                Label(Texts_HomeView.sensorManagementDeleteCalibration, systemImage: "trash")
            }
        }
    }

    private func delete(_ pending: PendingCalibrationDeletion) {
        let ids: Set<String>
        let request: Set<String>?
        switch pending {
        case .single(let id):
            ids = [id]
            request = ids
        case .all:
            ids = allCalibrationIDs
            request = nil
        }

        if let message = deletion.delete(request) {
            failureMessage = CalibrationDeletionMessage(text: message)
            return
        }

        let remaining = SensorManagementCalibrationList.removing(ids, current: currentCalibration, history: calibrationHistory)
        currentCalibration = remaining.current
        calibrationHistory = remaining.history
        onChanged()
    }

    private func calibrationSummaryView(calibration: SensorManagementCalibrationDisplay, isHistoric: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(calibration.timeStamp.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(.colorPrimary))
                Spacer()
                if isHistoric {
                    Text(Texts_HomeView.sensorManagementHistoricCalibration)
                        .font(.caption)
                        .foregroundStyle(Color(.systemGray))
                }
                if calibration.isDisabled {
                    Text(CalibrationDataTexts.text("off", "Off"))
                        .font(.caption)
                        .foregroundStyle(Color(.systemOrange))
                }
            }

            valueRow(title: Texts_HomeView.sensorManagementCalibrationBG, value: displayBgValue(calibration.bg), isHistoric: isHistoric)

            if calibration.showsCalculatedDetails {
                valueRow(
                    title: Texts_HomeView.sensorManagementCalibrationRaw,
                    value: calibration.rawValue.bgValueToString(mgDl: true) + " " + Texts_Common.mgdl,
                    isHistoric: isHistoric
                )
                valueRow(
                    title: Texts_HomeView.sensorManagementCalibrationSlope,
                    value: calibration.slope.formatted(.number.rounded(increment: 0.0001)),
                    isHistoric: isHistoric
                )
                valueRow(
                    title: Texts_HomeView.sensorManagementCalibrationIntercept,
                    value: calibration.intercept.formatted(.number.rounded(increment: 0.0001)),
                    isHistoric: isHistoric
                )
            }
        }
        .padding(.vertical, 4)
    }

    private func valueRow(title: String, value: String, isHistoric: Bool) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color(.colorSecondary))
            Spacer()
            Text(value)
                .foregroundStyle(isHistoric ? Color(.systemGray) : Color(.colorSecondary))
        }
    }

    private func displayBgValue(_ valueInMgDl: Double) -> String {
        valueInMgDl
            .mgDlToMmol(mgDl: isMgDl)
            .bgValueRounded(mgDl: isMgDl)
            .bgValueToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }
}

private enum PendingCalibrationDeletion {
    case single(String)
    case all

    var isAll: Bool {
        if case .all = self { return true }
        return false
    }
}

private struct CalibrationDeletionMessage: Identifiable {
    let id = UUID()
    let text: String
}

/// The lists the history screen shows once calibrations are deleted.
enum SensorManagementCalibrationList {
    /// The newest remaining valid calibration becomes the current one, the way `CalibrationsAccessor.lastCalibrationForActiveSensor`
    /// picks it. `history` is ordered newest first and does not contain `current`.
    static func removing(
        _ ids: Set<String>,
        current: SensorManagementCalibrationDisplay?,
        history: [SensorManagementCalibrationDisplay]
    ) -> (current: SensorManagementCalibrationDisplay?, history: [SensorManagementCalibrationDisplay]) {
        var remainingHistory = history.filter { !ids.contains($0.id) }
        var remainingCurrent = current
        if let value = remainingCurrent, ids.contains(value.id) {
            remainingCurrent = nil
        }
        if remainingCurrent == nil, let index = remainingHistory.firstIndex(where: { $0.isValid && !$0.isDisabled }) {
            remainingCurrent = remainingHistory.remove(at: index)
        }
        return (remainingCurrent, remainingHistory)
    }
}

struct SensorManagementCalibrationDisplay {
    let id: String
    let timeStamp: Date
    let slope: Double
    let intercept: Double
    let bg: Double
    let rawValue: Double
    let isValid: Bool
    /// Switched off on the calibration data screen.
    let isDisabled: Bool

    init(_ calibration: Calibration) {
        self.init(calibration, disabled: CalibrationDisabledStore.ids())
    }

    init(_ calibration: Calibration, disabled: Set<String>) {
        isDisabled = disabled.contains(calibration.id)
        id = calibration.id
        timeStamp = calibration.timeStamp
        slope = calibration.slope
        intercept = calibration.intercept
        bg = calibration.bg
        rawValue = calibration.rawValue
        isValid = calibration.sensorConfidence != 0 && calibration.slopeConfidence != 0
    }

    var showsCalculatedDetails: Bool {
        abs(slope) > 0.0001 || abs(intercept) > 0.0001
    }
}

// MARK: - Calibration data screen

/// Texts of the calibration data screen.
enum CalibrationDataTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("calibrationData." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

/// What the calibration data screen reads and changes. The application coordinator provides it.
struct CalibrationDataActions {
    /// The points, the fit curve and the errors of the active sensor, nil without a sensor.
    let load: () -> CalibrationData?
    /// Switches the calibrations of one point on or off. nil when it worked, otherwise the message to show.
    let setEnabled: (_ ids: [String], _ enabled: Bool) -> String?
    /// Changes the fingerstick value of one point and, with a date, its time. nil when it worked, otherwise the message to show.
    let edit: (_ ids: [String], _ fingerstickMgDl: Double, _ date: Date?) -> String?
    /// The sensor's own value near a time, nil without a reading there.
    let sensorMgDl: (_ date: Date) -> Double?
    /// The start of the active sensor, the earliest time a point can be moved to.
    let sensorStartDate: () -> Date?

    static let unavailable = CalibrationDataActions(
        load: { nil }, setEnabled: { _, _ in nil }, edit: { _, _, _ in nil }, sensorMgDl: { _ in nil }, sensorStartDate: { nil }
    )
}

private struct CalibrationDataMessage: Identifiable {
    let id = UUID()
    let text: String
}

/// A glucose value in the unit of the person, without the unit.
private func calibrationGlucoseText(_ mgDl: Double?, isMgDl: Bool) -> String {
    mgDl.map { $0.mgDlToMmolAndToString(mgDl: isMgDl) } ?? "-"
}

/// A difference of two glucose values in the unit of the person, with a sign when `signed`.
private func calibrationDifferenceText(_ mgDl: Double?, isMgDl: Bool, signed: Bool) -> String {
    guard let mgDl else { return "-" }
    let factor = isMgDl ? 1.0 : 10.0
    var value = (mgDl.mgDlToMmol(mgDl: isMgDl) * factor).rounded() / factor
    if value == 0 { value = 0 }
    let text = String(format: isMgDl ? "%.0f" : "%.1f", value)
    return signed && value > 0 ? "+" + text : text
}

/// The calibrations of the active sensor as points: the errors, the fit graph and a table. A tap changes a point, a swipe
/// switches it off or on again. The points stay stored, unlike the deletion on the history screen.
struct CalibrationDataView: View {
    let isMgDl: Bool
    let actions: CalibrationDataActions
    /// Called after a change, so the sensor screen behind this one is drawn again.
    let onChanged: () -> Void

    @State private var data: CalibrationData?
    @State private var editedPoint: CalibrationDataPoint?
    @State private var failureMessage: CalibrationDataMessage?

    private var unit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }
    private var sensorLabel: String { CalibrationDataTexts.text("sensor", "Sensor") }
    private var fingerstickLabel: String { CalibrationDataTexts.text("fingerstick", "Fingerstick") }
    private var modelLabel: String { CalibrationDataTexts.text("model", "Calibrated") }

    var body: some View {
        List {
            if let data, !data.points.isEmpty {
                errorSection(data)
                fitSection(data)
                pointsSection(data)
            } else {
                Section {
                    Text(CalibrationDataTexts.text("empty", "This sensor has no calibrations yet."))
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
        .navigationTitle(CalibrationDataTexts.text("title", "Calibration data"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { data = actions.load() }
        .sheet(item: $editedPoint) { point in
            CalibrationPointEditor(point: point, isMgDl: isMgDl, actions: actions) {
                reload()
            }
        }
        .alert(item: $failureMessage) { message in
            Alert(
                title: Text(Texts_Common.warning),
                message: Text(message.text),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
    }

    private func reload() {
        data = actions.load()
        onChanged()
    }

    private func toggle(_ point: CalibrationDataPoint) {
        if let message = actions.setEnabled(point.rowIDs, point.status == .disabled) {
            failureMessage = CalibrationDataMessage(text: message)
        }
        reload()
    }

    // MARK: errors

    private func errorSection(_ data: CalibrationData) -> some View {
        Section {
            summaryRow(
                title: CalibrationDataTexts.text("pointsUsed", "Points used"),
                value: "\(data.points.filter { $0.status == .used }.count) / \(data.points.count)"
            )
            summaryRow(
                title: CalibrationDataTexts.text("meanError", "Mean error"),
                value: errorText(data.meanErrorMgDl)
            )
            summaryRow(
                title: CalibrationDataTexts.text("maximumError", "Largest error"),
                value: errorText(data.maximumErrorMgDl)
            )
        }
    }

    private func errorText(_ mgDl: Double?) -> String {
        mgDl == nil ? "-" : calibrationDifferenceText(mgDl, isMgDl: isMgDl, signed: false) + " " + unit
    }

    private func summaryRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color(.colorPrimary))
            Spacer()
            Text(value)
                .foregroundStyle(Color(.colorSecondary))
        }
    }

    // MARK: graph

    /// A value in the unit of the person, as the graph shows it.
    private func shown(_ mgDl: Double) -> Double {
        mgDl.mgDlToMmol(mgDl: isMgDl)
    }

    /// The same range on both axes, so the dashed line where the fingerstick equals the sensor value is the diagonal.
    private func chartDomain(_ points: [CalibrationDataPoint]) -> ClosedRange<Double> {
        var values = [Double]()
        for point in points {
            values.append(shown(point.sensorMgDl))
            values.append(shown(point.fingerstickMgDl))
            if let model = point.modelMgDl { values.append(shown(model)) }
        }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let padding = max(high - low, shown(36)) * 0.2
        return max(low - padding, 0) ... (high + padding)
    }

    private func fitSection(_ data: CalibrationData) -> some View {
        let domain = chartDomain(data.points)
        return Section(header: Text(CalibrationDataTexts.text("fit", "Fit"))) {
            Chart {
                identityLine(domain)
                curveLine(data.curve)
                pointMarks(data.points)
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: domain)
            .chartXAxisLabel(sensorLabel + ", " + unit)
            .chartYAxisLabel(fingerstickLabel + ", " + unit)
            .chartPlotStyle { $0.clipped() }
            .chartLegend(.hidden)
            .frame(height: 260)
            .padding(.vertical, 8)
        }
    }

    @ChartContentBuilder
    private func identityLine(_ domain: ClosedRange<Double>) -> some ChartContent {
        ForEach([domain.lowerBound, domain.upperBound], id: \.self) { value in
            LineMark(x: .value(sensorLabel, value), y: .value(fingerstickLabel, value), series: .value("Line", "identity"))
                .foregroundStyle(Color(.systemGray3))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }

    /// The curve a new reading goes through.
    @ChartContentBuilder
    private func curveLine(_ curve: [CalibrationCurvePoint]) -> some ChartContent {
        ForEach(curve, id: \.sensorMgDl) { sample in
            LineMark(x: .value(sensorLabel, shown(sample.sensorMgDl)), y: .value(fingerstickLabel, shown(sample.mgDl)),
                     series: .value("Line", "fit"))
                .foregroundStyle(Color(.systemBlue))
        }
    }

    /// The points, and for the used ones how far the curve misses them.
    @ChartContentBuilder
    private func pointMarks(_ points: [CalibrationDataPoint]) -> some ChartContent {
        ForEach(points) { point in
            if point.status == .used, let model = point.modelMgDl {
                RuleMark(x: .value(sensorLabel, shown(point.sensorMgDl)), yStart: .value(modelLabel, shown(model)),
                         yEnd: .value(fingerstickLabel, shown(point.fingerstickMgDl)))
                    .foregroundStyle(Color(.systemBlue).opacity(0.6))
            }
            PointMark(x: .value(sensorLabel, shown(point.sensorMgDl)), y: .value(fingerstickLabel, shown(point.fingerstickMgDl)))
                .symbol { pointSymbol(point.status) }
        }
    }

    @ViewBuilder
    private func pointSymbol(_ status: CalibrationDataPoint.Status) -> some View {
        switch status {
        case .used:
            Circle().fill(Color(.systemBlue)).frame(width: 10, height: 10)
        case .older:
            Circle().fill(Color(.systemGray)).frame(width: 8, height: 8)
        case .disabled:
            Circle().strokeBorder(Color(.systemGray), lineWidth: 2).frame(width: 10, height: 10)
        }
    }

    // MARK: table

    private func pointsSection(_ data: CalibrationData) -> some View {
        Section(
            header: Text(CalibrationDataTexts.text("points", "Points") + ", " + unit),
            footer: Text(CalibrationDataTexts.text("footer", "Switching a point off or changing it recalculates the readings since then."))
        ) {
            ForEach(data.points) { point in
                Button {
                    editedPoint = point
                } label: {
                    pointRow(point)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        toggle(point)
                    } label: {
                        Text(point.status == .disabled
                             ? CalibrationDataTexts.text("switchOn", "Switch on")
                             : CalibrationDataTexts.text("switchOff", "Switch off"))
                    }
                    .tint(point.status == .disabled ? Color(.systemGreen) : Color(.systemOrange))
                }
            }
        }
    }

    private func pointRow(_ point: CalibrationDataPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(point.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(.colorPrimary))
                Spacer()
                if let badge = badge(point.status) {
                    Text(badge)
                        .font(.caption)
                        .foregroundStyle(point.status == .disabled ? Color(.systemOrange) : Color(.systemGray))
                }
            }
            HStack(spacing: 12) {
                pointValue(fingerstickLabel, calibrationGlucoseText(point.fingerstickMgDl, isMgDl: isMgDl))
                Spacer()
                pointValue(sensorLabel, calibrationGlucoseText(point.sensorMgDl, isMgDl: isMgDl))
            }
            HStack(spacing: 12) {
                pointValue(modelLabel, calibrationGlucoseText(point.modelMgDl, isMgDl: isMgDl))
                Spacer()
                pointValue(CalibrationDataTexts.text("error", "Error"),
                           calibrationDifferenceText(point.errorMgDl, isMgDl: isMgDl, signed: true))
            }
        }
        .font(.subheadline)
        .padding(.vertical, 2)
    }

    private func pointValue(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(Color(.colorSecondary))
            Text(value)
                .foregroundStyle(Color(.colorPrimary))
                .monospacedDigit()
        }
    }

    private func badge(_ status: CalibrationDataPoint.Status) -> String? {
        switch status {
        case .used: return nil
        case .disabled: return CalibrationDataTexts.text("off", "Off")
        case .older: return CalibrationDataTexts.text("older", "Not used any more")
        }
    }
}

/// Changes one point: whether it is used, its fingerstick value and its time.
private struct CalibrationPointEditor: View {
    let point: CalibrationDataPoint
    let isMgDl: Bool
    let actions: CalibrationDataActions
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isUsed: Bool
    @State private var valueText: String
    @State private var date: Date
    @State private var sensorMgDl: Double?
    @State private var failureMessage: CalibrationDataMessage?

    private let initialValueText: String

    init(point: CalibrationDataPoint, isMgDl: Bool, actions: CalibrationDataActions, onSaved: @escaping () -> Void) {
        self.point = point
        self.isMgDl = isMgDl
        self.actions = actions
        self.onSaved = onSaved
        initialValueText = calibrationGlucoseText(point.fingerstickMgDl, isMgDl: isMgDl)
        _isUsed = State(initialValue: point.status != .disabled)
        _valueText = State(initialValue: initialValueText)
        _date = State(initialValue: point.date)
        _sensorMgDl = State(initialValue: point.sensorMgDl)
    }

    private var valueChanged: Bool { valueText.trimmingCharacters(in: .whitespaces) != initialValueText }
    private var dateChanged: Bool { abs(date.timeIntervalSince(point.date)) >= 60 }
    private var enabledChanged: Bool { isUsed != (point.status != .disabled) }
    private var enteredMgDl: Double? { valueText.trimmingCharacters(in: .whitespaces).toDouble()?.mmolToMgdl(mgDl: isMgDl) }

    private var canSave: Bool {
        guard enabledChanged || valueChanged || dateChanged else { return false }
        if valueChanged, enteredMgDl == nil { return false }
        return !dateChanged || sensorMgDl != nil
    }

    private var dateRange: ClosedRange<Date> {
        let earliest = min(actions.sensorStartDate() ?? point.date, point.date)
        return earliest ... max(Date(), point.date)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(CalibrationDataTexts.text("usePoint", "Use this point"), isOn: $isUsed)
                }
                Section(footer: timeFooter) {
                    HStack {
                        Text(CalibrationDataTexts.text("fingerstick", "Fingerstick"))
                        Spacer()
                        TextField("", text: $valueText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        Text(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                    DatePicker(CalibrationDataTexts.text("time", "Time"), selection: $date, in: dateRange,
                               displayedComponents: [.date, .hourAndMinute])
                    HStack {
                        Text(CalibrationDataTexts.text("sensorAtTime", "Sensor then"))
                        Spacer()
                        Text(calibrationGlucoseText(sensorMgDl, isMgDl: isMgDl))
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }
            }
            .navigationTitle(CalibrationDataTexts.text("editTitle", "Calibration point"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.save) { save() }
                        .disabled(!canSave)
                }
            }
            .onChange(of: date) { _, newDate in
                sensorMgDl = abs(newDate.timeIntervalSince(point.date)) >= 60 ? actions.sensorMgDl(newDate) : point.sensorMgDl
            }
            .alert(item: $failureMessage) { message in
                Alert(
                    title: Text(Texts_Common.warning),
                    message: Text(message.text),
                    dismissButton: .default(Text(Texts_Common.Ok))
                )
            }
        }
    }

    @ViewBuilder
    private var timeFooter: some View {
        if dateChanged, sensorMgDl == nil {
            Text(CalibrationDataTexts.text("noReading", "The sensor has no reading near this time."))
        }
    }

    private func save() {
        var changed = false
        if valueChanged || dateChanged {
            // An unchanged value is passed on exactly, not as the rounded text.
            guard let value = valueChanged ? enteredMgDl : point.fingerstickMgDl else { return }
            if let message = actions.edit(point.rowIDs, value, dateChanged ? date : nil) {
                failureMessage = CalibrationDataMessage(text: message)
                return
            }
            changed = true
        }
        if enabledChanged, let message = actions.setEnabled(point.rowIDs, isUsed) {
            if changed { onSaved() }
            failureMessage = CalibrationDataMessage(text: message)
            return
        }
        onSaved()
        dismiss()
    }
}
