//
//  CalibrationView.swift
//  xdrip
//
//  Created by Paul Plant on 27/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UserNotifications
import os

/// Collects a calibration value and shows the checks that affect calibration quality.
struct CalibrationView: View {
    @Environment(\.dismiss) private var dismiss

    let canCalibrate: Bool
    let shouldWarnOnLargeCalibrationStep: Bool
    let currentBgDisplay: SensorManagementEnteredBgValue?
    let readiness: CalibrationReadiness
    let isMgDl: Bool
    let allowableBgRange: ClosedRange<Double>
    let onSubmitCalibration: (CalibrationSubmission) -> String?
    let onCalibrationSaved: () -> Void

    @State private var calibrationValue = ""
    @State private var showsReminderChoices = false
    @FocusState private var entryIsFocused: Bool
    @State private var showingLargeDifferenceConfirmation = false
    @State private var transientMessage: CalibrationViewMessage?

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataCalibrations)

    private var unit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }

    var body: some View {
        NavigationView {
            Form {
                Section(footer: calibrationEntryFooter) {
                    valuesView
                }

                readinessSection
            }
            .navigationTitle(Texts_HomeView.sensorManagementCalibrationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { actionButtons }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(Texts_Common.Cancel) {
                        dismiss()
                    }
                    .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .calibration)
                }
            }
            .onAppear { entryIsFocused = true }
        }
        .alert(item: $transientMessage) { message in
            Alert(title: Text(message.title), message: Text(message.message), dismissButton: .default(Text(Texts_Common.Ok)))
        }
        .alert(Texts_Common.warning, isPresented: $showingLargeDifferenceConfirmation) {
            Button(Texts_Common.Cancel, role: .cancel) {}
            Button(Texts_HomeView.calibrationButton) {
                executeCalibration(forcedLargeDelta: true)
            }
        } message: {
            Text(largeCalibrationDifferenceWarning ?? "")
        }
    }

    // MARK: the two values

    private var valuesView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CalibrationTexts.text("fingerstick", "fingerstick"))
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                    TextField(isMgDl ? "---" : "-.-", text: $calibrationValue)
                        .keyboardType(isMgDl ? .numberPad : .decimalPad)
                        .focused($entryIsFocused)
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .foregroundStyle(ConstantsAppColors.urgent)
                        .accessibilityLabel(Texts_HomeView.sensorManagementCalibrationValue)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(sensorCaption)
                        .font(.footnote)
                        .foregroundStyle(sensorValueIsOld ? ConstantsAppColors.caution : ConstantsAppColors.secondaryText)
                    HStack(alignment: .center, spacing: 8) {
                        Text(currentBgDisplay?.rawValue ?? "-")
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        CalibrationTrendLine(readings: readiness.readings)
                            .frame(height: 34)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(unit)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                Spacer()
                if let differenceText {
                    Text(String(format: CalibrationTexts.text("difference", "difference %@"), differenceText))
                        .fontWeight(.semibold)
                        .foregroundStyle(largeCalibrationDifferenceWarning == nil ? ConstantsAppColors.secondaryText : ConstantsAppColors.caution)
                }
            }
            .font(.footnote)
        }
        .padding(.vertical, 4)
    }

    private var sensorValueIsOld: Bool { currentBgDisplay?.isOld == true }

    /// "sensor now", or the age of the reading when it is not from now.
    private var sensorCaption: String {
        guard let currentBgDisplay, currentBgDisplay.isOld else { return CalibrationTexts.text("sensorNow", "sensor now") }
        return String(format: CalibrationTexts.text("sensorAge", "sensor, %@"), RootHomeGlucoseState.ageText(minutes: currentBgDisplay.minutesOld))
    }

    /// In the words of the adjustments screen.
    private var oldValueNote: String? {
        guard let currentBgDisplay, currentBgDisplay.isOld else { return nil }
        let date = currentBgDisplay.timeStamp
        return String(format: CalibrationTexts.text("sensorOld", "This is the reading of %@, not glucose now, so the difference from the fingerstick may be wrong."),
                      date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened))
    }

    /// Fingerstick and sensor apart, in the unit of the person and without a sign.
    private var differenceText: String? {
        guard let currentBgDisplay, let enteredCalibrationValueInMgDl else { return nil }
        return abs(enteredCalibrationValueInMgDl - currentBgDisplay.valueInMgDl).mgDlToMmolAndToString(mgDl: isMgDl)
    }

    // MARK: the verdict

    /// The level shown: trend and noise alone until a value is typed. An old sensor value is never a good time.
    private var shownLevel: CalibrationReadinessLevel {
        let level = evaluatedReadiness?.level ?? readiness.conditionsLevel
        return level == .good && sensorValueIsOld ? .caution : level
    }

    private var verdictTitle: String {
        switch shownLevel {
        case .bad, .caution:
            return CalibrationTexts.text("wait", "Better to wait")
        case .good:
            return largeCalibrationDifferenceWarning == nil
                ? CalibrationTexts.text("goodTime", "A good time")
                : CalibrationTexts.text("checkValue", "Check the value")
        }
    }

    private var verdictLevel: CalibrationReadinessLevel {
        shownLevel == .good && largeCalibrationDifferenceWarning != nil ? .caution : shownLevel
    }

    private var readinessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(verdictTitle, systemImage: verdictLevel.systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color(verdictLevel))
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    readinessRow(title: CalibrationTexts.text("trend", "Trend"), detail: trendDetail, level: readiness.stableTrend.level)
                    readinessRow(title: CalibrationTexts.text("noise", "Noise"), detail: readiness.sensorNoise.detail, level: readiness.sensorNoise.level)
                    if let evaluatedReadiness {
                        readinessRow(title: CalibrationTexts.text("value", "Value"), detail: evaluatedReadiness.calibrationValue.detail,
                                     level: evaluatedReadiness.calibrationValue.level)
                    }
                    if let differenceText {
                        let isLarge = largeCalibrationDifferenceWarning != nil
                        readinessRow(title: CalibrationTexts.text("differenceTitle", "Difference"),
                                     detail: isLarge ? CalibrationTexts.text("differenceLarge", "large") + ", " + differenceText : differenceText,
                                     level: isLarge || sensorValueIsOld ? .caution : .good)
                    }
                }
                .font(.subheadline)
                if let note = oldValueNote ?? lagNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                if let evaluatedReadiness, evaluatedReadiness.level != .good {
                    Text(evaluatedReadiness.summary)
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
            }
            .padding(.vertical, 4)
            .overlay {
                if verdictLevel != .good {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(color(verdictLevel).opacity(0.7), lineWidth: 1.5)
                        .padding(.horizontal, -8)
                        .padding(.vertical, -3)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func readinessRow(title: String, detail: String, level: CalibrationReadinessLevel) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(ConstantsAppColors.primaryText)
            Text(detail)
                .foregroundStyle(color(level))
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ level: CalibrationReadinessLevel) -> Color {
        switch level {
        case .good: return ConstantsAppColors.normal
        case .caution: return ConstantsAppColors.caution
        case .bad: return ConstantsAppColors.urgent
        }
    }

    private var trendDetail: String {
        let detail = readiness.stableTrend.detail
        guard let change = readiness.recentChange else { return detail }
        let amount = abs(change.mgDl).mgDlToMmolAndToString(mgDl: isMgDl)
        let sign = change.mgDl < 0 ? "-" : "+"
        return String(format: CalibrationTexts.text("trendChange", "%1$@, %2$@ in %3$d min"), detail, sign + amount, change.minutes)
    }

    /// Why a moving glucose makes a poor calibration.
    private var lagNote: String? {
        guard readiness.stableTrend.level != .good, let change = readiness.recentChange, change.mgDl != 0 else { return nil }
        return change.mgDl > 0
            ? CalibrationTexts.text("lagRising", "While glucose rises, the sensor lags behind the fingerstick.")
            : CalibrationTexts.text("lagFalling", "While glucose falls, the sensor still shows more than the fingerstick.")
    }

    // MARK: the buttons

    private var actionButtons: some View {
        HStack(spacing: 10) {
            if verdictLevel == .good {
                Button(action: submitCalibration) {
                    Text(Texts_HomeView.calibrationButton)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(ConstantsAppColors.accent)
                .disabled(!canCalibrate || !isCalibrationValueInRange)
            } else {
                Button { showsReminderChoices = true } label: {
                    Text(CalibrationTexts.text("remindLater", "Remind later"))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .confirmationDialog(CalibrationTexts.text("remindLater", "Remind later"), isPresented: $showsReminderChoices, titleVisibility: .visible) {
                    ForEach(CalibrationReminder.choices, id: \.self) { minutes in
                        Button(String(format: CalibrationTexts.text("remindIn", "In %d minutes"), minutes)) {
                            CalibrationReminder.schedule(inMinutes: minutes)
                            dismiss()
                        }
                    }
                    Button(Texts_Common.Cancel, role: .cancel) {}
                }
                Button(action: submitCalibration) {
                    Text(CalibrationTexts.text("anyway", "Calibrate anyway"))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .tint(color(verdictLevel))
                .disabled(!canCalibrate || !isCalibrationValueInRange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(ConstantsAppColors.groupedBackground)
    }

    private var calibrationEntryFooter: some View {
        Group {
            if let warningMessage = largeCalibrationDifferenceWarning {
                Text(warningMessage)
                    .foregroundStyle(ConstantsAppColors.caution)
            } else if !calibrationValue.isEmpty, !isCalibrationValueInRange {
                Text(CalibrationInput.rangeMessage(isMgDl: isMgDl, range: allowableBgRange))
            } else {
                Text(Texts_HomeView.sensorManagementCalibrationSafetyFooter)
            }
        }
    }

    private var enteredCalibrationValueInMgDl: Double? {
        CalibrationInput.validatedValue(calibrationValue.toDouble(), isMgDl: isMgDl, range: allowableBgRange)
    }

    private var isCalibrationValueInRange: Bool {
        enteredCalibrationValueInMgDl != nil
    }

    /// The entered fingerstick provides the range check. Trend and noise continue to come from
    /// the sensor's recent readings because a single fingerstick cannot establish either.
    private var evaluatedReadiness: CalibrationReadinessEvaluation? {
        guard let enteredCalibrationValueInMgDl else { return nil }
        return readiness.evaluating(calibrationValueInMgDl: enteredCalibrationValueInMgDl)
    }

    private var largeCalibrationDifferenceWarning: String? {
        guard let currentBgDisplay, let enteredCalibrationValueInMgDl else { return nil }
        let differenceInMgDl = abs(enteredCalibrationValueInMgDl - currentBgDisplay.valueInMgDl)
        guard differenceInMgDl > ConstantsCalibrationAlgorithms.maximumRecommendedCalibrationDifferenceInMgDl else { return nil }

        return String(
            format: Texts_HomeView.sensorManagementLargeCalibrationDifferenceWarningFormat,
            displayCalibrationDifferenceLimit()
        )
    }

    private func submitCalibration() {
        guard isCalibrationValueInRange else { return }
        if shouldWarnOnLargeCalibrationStep, largeCalibrationDifferenceWarning != nil {
            showingLargeDifferenceConfirmation = true
        } else {
            executeCalibration()
        }
    }

    private func executeCalibration(forcedLargeDelta: Bool = false) {
        guard let value = calibrationValue.toDouble(), let evaluatedReadiness else { return }

        let currentBgDescription = currentBgDisplay?.displayValueWithUnit(isMgDl: isMgDl) ?? "-"
        let calibrationDescription = displayEnteredCalibrationValueWithUnit(value)
        if forcedLargeDelta, largeCalibrationDifferenceWarning != nil {
            trace(
                "in submitCalibration, user forced calibration despite the large delta. current BG = %{public}@, calibration value = %{public}@, readiness: %{public}@",
                log: log,
                category: ConstantsLog.categoryApplicationDataCalibrations,
                type: .info,
                currentBgDescription,
                calibrationDescription,
                evaluatedReadiness.traceDescription
            )
        }

        trace(
            "calibration guidance submitted. current BG = %{public}@, calibration value = %{public}@, readiness: %{public}@, large difference warning = %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataCalibrations,
            type: .info,
            currentBgDescription,
            calibrationDescription,
            evaluatedReadiness.traceDescription,
            largeCalibrationDifferenceWarning == nil ? "none" : "shown"
        )

        let submission = CalibrationSubmission(enteredValue: value, isMgDl: isMgDl, readiness: evaluatedReadiness)
        if let errorMessage = onSubmitCalibration(submission) {
            transientMessage = CalibrationViewMessage(title: Texts_Common.warning, message: errorMessage)
        } else {
            CalibrationReminder.cancel()
            onCalibrationSaved()
            dismiss()
        }
    }

    private func displayCalibrationDifferenceLimit() -> String {
        let value = ConstantsCalibrationAlgorithms.maximumRecommendedCalibrationDifferenceInMgDl
            .mgDlToMmol(mgDl: isMgDl)
            .bgValueRounded(mgDl: isMgDl)
        return value.bgValueToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    private func displayEnteredCalibrationValueWithUnit(_ value: Double) -> String {
        let roundedValue = value.bgValueRounded(mgDl: isMgDl)
        return roundedValue.bgValueToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

}

struct SensorManagementEnteredBgValue {
    let rawValue: String
    let valueInMgDl: Double
    let timeStamp: Date
    let minutesOld: Int
    /// Older than Home shows a value as current.
    let isOld: Bool

    init(rawValue: String, valueInMgDl: Double, timeStamp: Date, now: Date = Date()) {
        let age = now.timeIntervalSince(timeStamp)
        self.rawValue = rawValue
        self.valueInMgDl = valueInMgDl
        self.timeStamp = timeStamp
        minutesOld = max(0, Int(age / 60))
        isOld = age > ActiveSensorStatus.staleAfter
    }

    func displayValueWithUnit(isMgDl: Bool) -> String {
        rawValue + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }
}

private struct CalibrationViewMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Texts of the calibration screen.
enum CalibrationTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("calibration." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

/// The sensor's last half hour as a small line.
private struct CalibrationTrendLine: View {
    let readings: [CalibrationReadinessReading]

    var body: some View {
        Canvas { context, size in
            guard readings.count > 1, let first = readings.first, let last = readings.last else { return }
            let span = last.timeStamp.timeIntervalSince(first.timeStamp)
            guard span > 0 else { return }
            let values = readings.map { $0.valueInMgDl }
            let middle = ((values.min() ?? 0) + (values.max() ?? 0)) / 2
            // At least 36 mg/dL (2 mmol/L) high, so that a calm line looks calm.
            let height = max((values.max() ?? 0) - (values.min() ?? 0), 36)
            let inset: CGFloat = 4
            let points = readings.map { reading -> CGPoint in
                let x = reading.timeStamp.timeIntervalSince(first.timeStamp) / span
                let y = 0.5 - (reading.valueInMgDl - middle) / height
                return CGPoint(x: inset + CGFloat(x) * (size.width - 2 * inset), y: inset + CGFloat(y) * (size.height - 2 * inset))
            }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(ConstantsAppColors.normal), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let end = points.last {
                context.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(ConstantsAppColors.normal))
            }
        }
        .accessibilityHidden(true)
    }
}

/// "Remind later" on the calibration screen: one notification, replaced by the next one and dropped by a calibration.
enum CalibrationReminder {
    static let identifier = "calibrationReminder"
    static let choices = [15, 30, 60]

    static func schedule(inMinutes minutes: Int) {
        let content = UNMutableNotificationContent()
        content.title = CalibrationTexts.text("reminderTitle", "Calibration")
        content.body = CalibrationTexts.text("reminderBody", "Look whether the glucose is steady now. If it is, measure and calibrate.")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(minutes * 60), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger),
                                               withCompletionHandler: nil)
    }

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
