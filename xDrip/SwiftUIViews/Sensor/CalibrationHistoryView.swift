//
//  CalibrationHistoryView.swift
//  xdrip
//
//  Created by Paul Plant on 27/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// What the history screen needs to delete calibrations. The application coordinator provides it.
struct CalibrationDeletionActions {
    /// True while the active sensor's calibrations are applied by the app itself, so deleting one changes the readings.
    let isAvailable: () -> Bool
    /// Deletes the calibrations with these ids and recalculates the readings they influenced; nil deletes every
    /// calibration of the active sensor (the list shows only the last days, older rows would stay otherwise).
    /// - returns: nil when it worked, otherwise the message to show
    let delete: (Set<String>?) -> String?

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
        if remainingCurrent == nil, let index = remainingHistory.firstIndex(where: { $0.isValid }) {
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

    init(_ calibration: Calibration) {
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
