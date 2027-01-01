//
//  SnoozeView.swift
//  xdrip
//
//  Created by Paul Plant on 13/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UIKit

/// Shows which alarms work now and which are silent, and snoozes one or all of them.
///
/// Alert state and snooze actions remain in `SnoozeViewModel`. This view owns only presentation and
/// dismissal of the picker used by configurable snooze periods.
struct SnoozeView: View {
    @StateObject private var viewModel: SnoozeViewModel
    @Environment(\.presentationMode) private var presentationMode: Binding<PresentationMode>

    init(viewModel: SnoozeViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Group {
                        if let until = viewModel.allSnoozedUntil {
                            allSnoozedCard(until: until)
                        } else {
                            summaryCard
                        }
                    }
                    .listRowBackground(summaryBackground)
                }

                alarmSection(viewModel.allSnoozedUntil == nil ? Texts_HomeView.alarmsSilent : Texts_HomeView.alarmsSilentWithAll,
                             rows: viewModel.rows.filter { $0.state.isSnoozed })
                alarmSection(viewModel.quietWindowUntil == nil ? Texts_HomeView.alarmsWorking : Texts_HomeView.alarmsOnWithoutSound, rows: viewModel.rows.filter { $0.state == .working })
                alarmSection(Texts_HomeView.alarmsOffBySchedule, rows: viewModel.rows.filter { $0.state == .offBySchedule })
            }
            .navigationTitle(Texts_HomeView.alarmsNowTitle)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SheetCloseButton {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .snooze)
                }
            }
            .listStyle(.insetGrouped)
            .task {
                // Keep the remaining times true while the screen stays open.
                while !Task.isCancelled {
                    viewModel.refresh()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
        }
        .overlay {
            // Keep the Snooze screen visually behind its duration picker.
            if viewModel.pickerData != nil {
                Color.black.opacity(0.65)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $viewModel.pickerData) { pickerData in
            // Pickers opened from the Snooze screen use the normal in-app presentation.
            StandardSnoozePickerView(pickerData: pickerData)
        }
        .onDisappear {
            UserDefaults.standard.updateSnoozeStatus.toggle()
        }
    }

    // MARK: - Summary

    private var summaryBackground: some View {
        Color(.secondarySystemGroupedBackground)
            .overlay(ThemeColor.caution.opacity(viewModel.allSnoozedUntil == nil ? 0 : 0.18))
    }

    /// How many alarms work, and silence for all of them in one tap.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: viewModel.rows.isEmpty ? "bell.slash" : "bell")
                    .foregroundStyle(viewModel.summaryColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.summaryText)
                        .foregroundStyle(Color(.colorPrimary))
                    if viewModel.urgentIsSnoozed {
                        Text(Texts_HomeView.snoozeUrgentAlarms)
                            .font(.subheadline)
                            .foregroundStyle(ThemeColor.urgent)
                    }
                    if let offText = viewModel.offText {
                        Text(offText)
                            .font(.subheadline)
                            .foregroundStyle(viewModel.veryLowIsOff ? ThemeColor.urgent : Color(.colorSecondary))
                    }
                }
            }
            .font(.headline)
            .accessibilityElement(children: .combine)

            if let until = viewModel.quietWindowUntil {
                VStack(alignment: .leading, spacing: 8) {
                    quietWindowText(until: until)
                    Button(ExperimentalTexts.text("quietEnd", "End now"), action: viewModel.endQuietWindow)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(ThemeColor.caution)
                }
            }

            if !viewModel.rows.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { silenceAllControls }
                    VStack(alignment: .leading, spacing: 8) { silenceAllControls }
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// The quiet window takes the sound from every alarm: until when, and what still gets through.
    private func quietWindowText(until: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(String(format: Texts_HomeView.quietWindowFormat, SnoozeViewModel.untilText(until)), systemImage: "moon.zzz")
                .foregroundStyle(ThemeColor.caution)
            Text(viewModel.quietWindowDetail)
                .foregroundStyle(Color(.colorSecondary))
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var silenceAllControls: some View {
        Text(Texts_HomeView.silenceForAll)
            .font(.subheadline)
            .foregroundStyle(Color(.colorSecondary))
            .fixedSize()
        HStack(spacing: 8) {
            ForEach(SnoozeViewModel.quickMinutes, id: \.self) { minutes in
                Button(SnoozeViewModel.durationText(minutes: minutes)) {
                    viewModel.snoozeAll(minutes: minutes)
                }
            }
            Button(Texts_HomeView.otherDuration, action: viewModel.presentSnoozeAllPicker)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(ConstantsAppColors.toolbarNeutralAction)
        .fixedSize()
    }

    /// Everything is silent: until when, that it includes the very low alarm, and the way out.
    private func allSnoozedCard(until: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(Texts_HomeView.allAlarmsSilent, systemImage: "bell.slash.fill")
                .font(.headline)
                .foregroundStyle(ThemeColor.caution)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(SnoozeViewModel.untilText(until))
                        .foregroundStyle(Color(.colorPrimary))
                    if viewModel.rows.contains(where: { $0.alertKind == .verylow }) {
                        Text(Texts_HomeView.veryLowIsSilentToo)
                            .foregroundStyle(ThemeColor.caution)
                    }
                }
                .font(.subheadline)
                Spacer(minLength: 0)
                Button(Texts_HomeView.turnAllOn, action: viewModel.unsnoozeAll)
                    .font(.body.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(ThemeColor.caution)
            }
            if let until = viewModel.quietWindowUntil {
                quietWindowText(until: until)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Alarms

    @ViewBuilder private func alarmSection(_ title: String, rows: [SnoozeViewModel.Row]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    alarmRow(row)
                }
            } header: {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                    .textCase(nil)
            }
        }
    }

    private func alarmRow(_ row: SnoozeViewModel.Row) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.state.isSnoozed ? "bell.slash" : "bell")
                .font(.system(size: 17))
                .foregroundStyle(row.color)
                .frame(width: 36, height: 36)
                .background(row.color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.alertKind.shortTitle)
                    .foregroundStyle(Color(.colorPrimary))
                if let detail = row.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
                if let until = row.until, viewModel.allSnoozedUntil == nil {
                    Text(SnoozeViewModel.untilText(until))
                        .font(.footnote)
                        .foregroundStyle(ThemeColor.caution)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if let until = row.until, viewModel.allSnoozedUntil != nil {
                Text(String(format: Texts_HomeView.untilFormat, SnoozeViewModel.timeText(until)))
                    .font(.subheadline)
                    .foregroundStyle(ThemeColor.caution)
            } else if row.state.isSnoozed {
                Button(Texts_HomeView.turnAlarmOn) { viewModel.unsnooze(row.alertKind) }
                    .buttonStyle(.borderedProminent)
                    .tint(ThemeColor.caution)
            } else {
                Button(Texts_Alerts.snooze) { viewModel.presentPicker(for: row.alertKind) }
                    .buttonStyle(.bordered)
                    .tint(ConstantsAppColors.toolbarNeutralAction)
            }
        }
        .font(.body)
        .buttonBorderShape(.capsule)
        .padding(.vertical, 2)
    }
}

/// Builds active alert rows and applies snooze or unsnooze commands through `AlertManager`.
@MainActor final class SnoozeViewModel: ObservableObject {
    enum RowState: Equatable {
        case working
        case snoozed(until: Date)
        /// The alarm is on, but the alarm type of this time of day is switched off.
        case offBySchedule

        var isSnoozed: Bool {
            if case .snoozed = self { return true }
            return false
        }
    }

    struct Row: Identifiable {
        let alertKind: AlertKind
        /// "below 3.9, urgent".
        let detail: String?
        let state: RowState

        var id: Int { alertKind.rawValue }

        var until: Date? {
            if case let .snoozed(until) = state { return until }
            return nil
        }

        /// Orange is kept for what is silent, so it is never taken for a working alarm.
        var color: Color {
            switch state {
            case .snoozed: return ThemeColor.caution
            case .offBySchedule: return Color(.colorTertiary)
            case .working:
                switch alertKind {
                case .verylow, .low: return ThemeColor.urgent
                case .high, .veryhigh: return ThemeColor.warning
                default: return Color(.colorSecondary)
                }
            }
        }
    }

    /// The periods that silence everything with one tap. The picker has the rest.
    static let quickMinutes = [30, 60]

    @Published private(set) var rows: [Row] = []
    @Published private(set) var allSnoozedUntil: Date?
    @Published private(set) var urgentIsSnoozed = false
    /// The end of the quiet window, which takes the sound from every alarm while it runs.
    @Published private(set) var quietWindowUntil: Date?
    /// Alarms of a low, a high or missing readings that are switched off in Settings.
    @Published private(set) var offKinds: [AlertKind] = []
    @Published var pickerData: SnoozePickerData?

    private let alertManager: AlertManager

    init(alertManager: AlertManager) {
        self.alertManager = alertManager
    }

    func refresh() {
        // Apply the shared snooze-all rules.
        let snoozeStatus = alertManager.snoozeStatus()

        if snoozeStatus == .allSnoozed {
            allSnoozedUntil = UserDefaults.standard.snoozeAllAlertsUntilDate
        } else {
            allSnoozedUntil = nil
            if UserDefaults.standard.snoozeAllAlertsFromDate != nil {
                UserDefaults.standard.snoozeAllAlertsFromDate = nil
            }
        }
        urgentIsSnoozed = snoozeStatus == .urgent
        quietWindowUntil = ExperimentalQuietWindow.until()
        offKinds = alertManager.offAlertKinds()
        rows = createRows()
    }

    func snoozeAll(minutes: Int) {
        UserDefaults.standard.snoozeAllAlertsFromDate = Date()
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(Double(minutes) * 60)
        refresh()
    }

    /// Every alarm sounds again, also one snoozed by itself and with the quiet window over.
    func unsnoozeAll() {
        alertManager.turnAllAlarmsOn()
        refresh()
    }

    func endQuietWindow() {
        ExperimentalQuietWindow.end()
        QuietWindowNotice.ended()
        refresh()
    }

    func unsnooze(_ alertKind: AlertKind) {
        alertManager.unSnooze(alertKind: alertKind)
        refresh()
    }

    func presentPicker(for alertKind: AlertKind) {
        pickerData = SnoozePickerData(
            alertManager.createPickerViewData(
                forAlertKind: alertKind,
                content: nil,
                actionHandler: { self.refresh() },
                cancelHandler: {
                    self.alertManager.unSnooze(alertKind: alertKind)
                    self.refresh()
                }
            )
        )
    }

    private func createRows() -> [Row] {
        alertManager.enabledAlertKinds().map { alertKind in
            let snoozeValue = alertManager.getSnoozeParameters(alertKind: alertKind).getSnoozeValue()
            let entry = alertManager.currentAlertEntry(forAlertKind: alertKind)
            let ownUntil = snoozeValue.isSnoozed ? snoozeValue.remainingSeconds.map { Date(timeIntervalSinceNow: Double($0)) } : nil

            let state: RowState
            if let until = [ownUntil, allSnoozedUntil].compactMap({ $0 }).max() {
                state = .snoozed(until: until)
            } else {
                state = !entry.isDisabled && entry.alertType.enabled ? .working : .offBySchedule
            }

            var detail = [alertKind.conditionText(value: Int(entry.value), triggerValue: Int(entry.triggerValue),
                                                  limitMgDl: VehicleMode.lowAlarmValueMgDl(for: alertKind, entryValue: Double(entry.value)))]
            if alertKind.alertUrgencyType() == .urgent { detail.append(Texts_Alerts.urgentAdjective) }
            return Row(alertKind: alertKind, detail: detail.compactMap { $0 }.joined(separator: ", ").toNilIfLength0(), state: state)
        }
    }

    func presentSnoozeAllPicker() {
        // Default to the closest configured Snooze All duration.
        let snoozeValueMinutes = ConstantsAlerts.snoozeValueMinutes
        let defaultRow = snoozeValueMinutes.lastIndex { $0 <= ConstantsAlerts.defaultSnoozeAllPeriodInMinutes } ?? 0

        pickerData = SnoozePickerData(PickerViewData(
            withMainTitle: Texts_HomeView.snoozeAllTitle,
            withSubTitle: Texts_Alerts.selectSnoozeTime,
            withData: ConstantsAlerts.snoozeValueStrings,
            selectedRow: defaultRow,
            withPriority: .high,
            actionButtonText: Texts_Alerts.snooze,
            cancelButtonText: Texts_Common.Cancel,
            isFullScreen: true,
            onActionClick: { self.snoozeAll(minutes: snoozeValueMinutes[$0]) },
            onCancelClick: { self.refresh() },
            didSelectRowHandler: nil
        ))
    }

    // MARK: - Texts

    private var silentCount: Int { rows.filter { $0.state != .working }.count }

    var summaryText: String {
        switch silentCount {
        case 0 where rows.isEmpty: return Texts_HomeView.noAlarmIsOn
        case _ where quietWindowUntil != nil: return Texts_HomeView.alarmsWithoutSound
        case 0: return Texts_HomeView.allAlarmsWork
        case 1 where rows.count > 1: return Texts_HomeView.allAlarmsWorkButOne
        default: return String(format: Texts_HomeView.alarmsSilentOfFormat, silentCount, rows.count)
        }
    }

    var summaryColor: Color {
        if urgentIsSnoozed || veryLowIsOff || rows.isEmpty { return ThemeColor.urgent }
        return silentCount > 0 || quietWindowUntil != nil ? ThemeColor.caution : ThemeColor.normal
    }

    /// The alarms that are off in Settings or at this hour, the most important first.
    private var kindsThatAreOff: [AlertKind] {
        offKinds + rows.filter { $0.state == .offBySchedule }.map(\.alertKind)
    }

    var veryLowIsOff: Bool { kindsThatAreOff.contains(.verylow) }

    /// "Off: Very low, High".
    var offText: String? {
        guard !rows.isEmpty, !kindsThatAreOff.isEmpty else { return nil }
        return String(format: Texts_HomeView.alarmsOffFormat, kindsThatAreOff.map(\.shortTitle).joined(separator: ", "))
    }

    /// What an alarm does in the quiet window, and when a low sounds all the same.
    var quietWindowDetail: String {
        String(format: ExperimentalQuietWindow.mode() == .vibrateOnly ? Texts_HomeView.quietWindowVibratesFormat : Texts_HomeView.quietWindowSilentFormat,
               ExperimentalQuietWindow.breakthroughMinutes())
    }

    /// "until 22:30, 1 hr 10 min left".
    static func untilText(_ until: Date, now: Date = Date()) -> String {
        // Counts a begun minute, so the last one does not read as zero.
        let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
        return String(format: Texts_HomeView.untilWithRemainingFormat, timeText(until, now: now), durationText(minutes: minutes))
    }

    /// The time, with the date when it is not today.
    static func timeText(_ date: Date, now: Date = Date()) -> String {
        date.formatted(date: Calendar.current.isDate(date, inSameDayAs: now) ? .omitted : .numeric, time: .shortened)
    }

    static func durationText(minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: Double(minutes) * 60) ?? "\(minutes) \(Texts_Common.minuteshort)"
    }
}

/// Value model used to present the shared snooze-duration picker as a SwiftUI sheet.
struct SnoozePickerData: Identifiable {
    let id = UUID()
    let pickerViewData: PickerViewData

    init(_ pickerViewData: PickerViewData) {
        self.pickerViewData = pickerViewData
    }
}

/// Visual scale and action treatment for normal selection and alert handling.
private enum SnoozePickerPresentation {
    case standard
    case standardAlert
    case largeAlert

    var isAlert: Bool {
        self != .standard
    }

    var isLarge: Bool {
        self == .largeAlert
    }

    var iconSize: CGFloat {
        isLarge ? 42 : 28
    }

    var iconWidth: CGFloat {
        isLarge ? 54 : 40
    }

    var titleFont: Font {
        isLarge ? .system(size: 40, weight: .bold) : .title2.weight(.bold)
    }

    var subtitleFont: Font {
        isLarge ? .title2.weight(.semibold) : .body
    }

    var detents: Set<PresentationDetent> {
        // The alert picker needs more room than the standard sheet without obscuring the whole app.
        isLarge ? [.fraction(0.7)] : [.height(390)]
    }
}

/// Shared dark shell that keeps both picker variants structurally identical.
private struct SnoozePickerSheetLayout<Content: View>: View {
    let presentation: SnoozePickerPresentation
    let title: String?
    let subtitle: String?
    let accentColor: Color
    let cancelTitle: String
    let confirmationTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let content: Content

    init(
        presentation: SnoozePickerPresentation,
        title: String?,
        subtitle: String?,
        accentColor: Color,
        cancelTitle: String,
        confirmationTitle: String,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.presentation = presentation
        self.title = title
        self.subtitle = subtitle
        self.accentColor = accentColor
        self.cancelTitle = cancelTitle
        self.confirmationTitle = confirmationTitle
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        ZStack {
            ConstantsAppColors.homePanelBackground
                .ignoresSafeArea()

            VStack(spacing: 4) {
                HStack(spacing: 14) {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: presentation.iconSize, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: presentation.iconWidth)

                    VStack(alignment: .leading, spacing: presentation.isLarge ? 6 : 3) {
                        if let title, !title.isEmpty {
                            Text(title)
                                .font(presentation.titleFont)
                                .foregroundStyle(ConstantsAppColors.primaryText)
                                .minimumScaleFactor(0.75)
                        }

                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(presentation.subtitleFont)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 8)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                actionButtons
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var actionButtons: some View {
        HStack(spacing: 0) {
            if presentation.isAlert {
                // Alert actions retain their red/green meaning at the selected presentation scale.
                Button(action: onCancel) {
                    alertButtonLabel(cancelTitle)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(ConstantsAppColors.urgent)
                    .foregroundStyle(.white)

                Spacer(minLength: 24)

                Button(action: onConfirm) {
                    alertButtonLabel(confirmationTitle)
                }
                    .buttonStyle(.borderedProminent)
                    .tint(ConstantsAppColors.normal)
                    .foregroundStyle(.white)
            } else {
                // In-app snoozing uses normal-sized buttons while preserving the same bottom layout.
                Button(action: onCancel) {
                    Text(cancelTitle)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(ConstantsAppColors.toolbarNeutralAction)

                Spacer(minLength: 24)

                Button(action: onConfirm) {
                    Text(confirmationTitle)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        // The large variant remains prominent through its typography and colors without oversized controls.
        .controlSize(.regular)
    }

    private func alertButtonLabel(_ title: String) -> some View {
        Text(title)
            .font(presentation.isLarge ? .title2.weight(.bold) : .body.weight(.semibold))
            // Increase only the large alert's visible button and tap target without fixed sizing.
            .padding(.horizontal, presentation.isLarge ? 10 : 0)
            .padding(.vertical, presentation.isLarge ? 6 : 0)
    }
}

/// UIKit-backed wheel used only where larger row heights are required for alarm handling.
private struct LargeSnoozeWheelPicker: UIViewRepresentable {
    let data: [String]
    @Binding var selectedRow: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIPickerView {
        let pickerView = UIPickerView()
        pickerView.backgroundColor = .clear
        pickerView.dataSource = context.coordinator
        pickerView.delegate = context.coordinator
        pickerView.selectRow(selectedRow, inComponent: 0, animated: false)
        return pickerView
    }

    func updateUIView(_ pickerView: UIPickerView, context: Context) {
        context.coordinator.parent = self
        pickerView.reloadAllComponents()

        if pickerView.selectedRow(inComponent: 0) != selectedRow {
            pickerView.selectRow(selectedRow, inComponent: 0, animated: false)
        }
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var parent: LargeSnoozeWheelPicker

        init(_ parent: LargeSnoozeWheelPicker) {
            self.parent = parent
        }

        func numberOfComponents(in pickerView: UIPickerView) -> Int {
            1
        }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            parent.data.count
        }

        func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
            56
        }

        func pickerView(
            _ pickerView: UIPickerView,
            viewForRow row: Int,
            forComponent component: Int,
            reusing view: UIView?
        ) -> UIView {
            let label = (view as? UILabel) ?? UILabel()
            label.backgroundColor = .clear
            label.adjustsFontForContentSizeCategory = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
                for: UIFont.systemFont(ofSize: 36, weight: .bold),
                maximumPointSize: 42
            )
            label.text = parent.data[row]
            label.textAlignment = .center
            label.textColor = .label
            return label
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            parent.selectedRow = row
        }
    }
}

/// Shared snooze selection and callback handling with presentation-specific content.
private struct SnoozePickerPresentationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedRow: Int
    @State private var actionWasHandled = false

    let pickerData: SnoozePickerData
    let presentation: SnoozePickerPresentation

    init(pickerData: SnoozePickerData, presentation: SnoozePickerPresentation) {
        self.pickerData = pickerData
        self.presentation = presentation
        _selectedRow = State(initialValue: pickerData.pickerViewData.selectedRow)
    }

    var body: some View {
        SnoozePickerSheetLayout(
            presentation: presentation,
            // Both normal-scale variants keep the standard title hierarchy and neutral icon.
            title: presentation.isLarge
                ? pickerData.pickerViewData.largePresentationTitle ?? pickerData.pickerViewData.mainTitle
                : pickerData.pickerViewData.subTitle,
            subtitle: presentation.isLarge
                ? nil
                : pickerData.pickerViewData.mainTitle,
            accentColor: presentation.isLarge
                ? pickerData.pickerViewData.priority == .high
                    ? ConstantsAppColors.urgent
                    : ConstantsAppColors.accent
                : Color(.colorSecondary),
            cancelTitle: pickerData.pickerViewData.cancelTitle ?? Texts_Common.Cancel,
            confirmationTitle: presentation.isAlert
                ? pickerData.pickerViewData.actionTitle ?? Texts_Alerts.snooze
                : Texts_Common.Ok,
            onCancel: cancel,
            onConfirm: confirm
        ) {
            picker
        }
        .presentationDetents(presentation.detents)
        .interactiveDismissDisabled(presentation.isLarge)
        .onDisappear(perform: handleInteractiveDismissal)
    }

    @ViewBuilder private var picker: some View {
        if presentation.isLarge {
            // SwiftUI's wheel has a fixed row height, so the alarm variant uses native oversized rows.
            LargeSnoozeWheelPicker(
                data: pickerData.pickerViewData.data,
                selectedRow: $selectedRow
            )
            .frame(maxWidth: .infinity, minHeight: 250)
            .onChange(of: selectedRow, perform: selectionChanged)
        } else {
            Picker("", selection: $selectedRow) {
                ForEach(pickerData.pickerViewData.data.indices, id: \.self) { index in
                    Text(pickerData.pickerViewData.data[index])
                        .tag(index)
                }
            }
            .pickerStyle(.wheel)
            .onChange(of: selectedRow, perform: selectionChanged)
        }
    }

    private func selectionChanged(_ selectedRow: Int) {
        pickerData.pickerViewData.didSelectRowHandler?(selectedRow)
    }

    private func cancel() {
        actionWasHandled = true
        pickerData.pickerViewData.cancelHandler?()
        finish()
    }

    private func confirm() {
        actionWasHandled = true
        pickerData.pickerViewData.actionHandler(selectedRow)
        finish()
    }

    private func handleInteractiveDismissal() {
        // Both normal-scale pickers are swipeable and treat dismissal exactly like Cancel.
        guard !presentation.isLarge, !actionWasHandled else { return }

        actionWasHandled = true
        pickerData.pickerViewData.cancelHandler?()
        UserDefaults.standard.updateSnoozeStatus.toggle()
    }

    private func finish() {
        UserDefaults.standard.updateSnoozeStatus.toggle()
        dismiss()
    }
}

/// Normal-scale snooze picker used by controls inside the app.
struct StandardSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .standard)
    }
}

/// Standard picker layout with the same red/green actions as the oversized alert view.
struct StandardAlertSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .standardAlert)
    }
}

/// Oversized snooze picker used when an alert demands immediate attention.
struct LargeSnoozePickerView: View {
    let pickerData: SnoozePickerData

    var body: some View {
        SnoozePickerPresentationView(pickerData: pickerData, presentation: .largeAlert)
    }
}

// MARK: - Alarm screen

/// The state of the full alarm screen. A new notification of the same alarm replaces `pickerViewData`
/// in place, so the screen is not closed and shown again with every reading.
@MainActor final class AlarmScreenModel: ObservableObject, Identifiable {
    nonisolated let id = UUID()
    let kind: AlertKind
    /// The snooze actions of the newest notification of this alarm.
    @Published var pickerViewData: PickerViewData

    init(kind: AlertKind, pickerViewData: PickerViewData) {
        self.kind = kind
        self.pickerViewData = pickerViewData
    }
}

/// What the alarm screen reads: the current reading worded as on Home, and the readings of its chart.
struct AlarmScreenSnapshot {
    static let chartHours = 3.0

    var glucose = RootHomeGlucoseState()
    var readingValues: [Double] = []
    var readingDates: [Date] = []
    /// "0.8 U" of insulin still working, as Home shows it; nil where the app does not know it.
    var insulinOnBoard: String?

}

/// Which way an alarm points. It sets the screen's colour and its one-tap snooze periods.
enum AlarmScreenFamily {
    case low, high, other

    init(_ kind: AlertKind) {
        switch kind {
        case .verylow, .low, .predictedLow, .fastdrop: self = .low
        case .veryhigh, .high, .predictedHigh, .persistentHigh, .fastrise: self = .high
        default: self = .other
        }
    }

    /// Snooze periods offered as buttons, in minutes. Each one is in `ConstantsAlerts.snoozeValueMinutes`.
    /// A low alarm offers short ones only: a long snooze there takes the extra step of the full list.
    var quickSnoozeMinutes: [Int] {
        switch self {
        case .low: return [10, 15, 30, 45, 60, 120]
        case .high: return [30, 60, 120, 240, 360, 480]
        case .other: return [15, 30, 60, 120, 240, 480]
        }
    }

    /// The buttons under the large one: five periods, without the one the large button already offers.
    func gridSnoozeMinutes(defaultMinutes: Int) -> [Int] {
        Array(quickSnoozeMinutes.filter { $0 != defaultMinutes }.prefix(5))
    }

    var tint: Color {
        switch self {
        case .low: return ConstantsAppColors.urgent
        case .high: return ConstantsAppColors.caution
        case .other: return ConstantsAppColors.accent
        }
    }

    var textOnTint: Color {
        self == .high ? .black : .white
    }

    var symbolName: String {
        switch self {
        case .low: return "arrow.down.circle.fill"
        case .high: return "arrow.up.circle.fill"
        case .other: return "bell.circle.fill"
        }
    }
}

/// Full screen of a fired alarm: the current value, the last three hours and large snooze buttons,
/// after Glucy's alarm screen. Used while "Large Snooze Screen" is on. The buttons run the same
/// actions as the alarm's snooze picker.
struct AlarmScreenView: View {
    @ObservedObject var model: AlarmScreenModel
    let snapshot: @MainActor () -> AlarmScreenSnapshot
    /// The carbs form that a low alarm offers; its argument closes the form. The alarm stays: writing carbs snoozes nothing.
    var carbsEntry: ((@escaping () -> Void) -> AnyView)?

    @State private var showsCarbsEntry = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var shown = AlarmScreenSnapshot()
    @State private var answered = false

    private var family: AlarmScreenFamily { AlarmScreenFamily(model.kind) }
    private var picker: PickerViewData { model.pickerViewData }

    /// The alarm type's own snooze period, as a row of the picker data. The large button offers it.
    private var defaultRow: Int {
        picker.data.indices.contains(picker.selectedRow) ? picker.selectedRow : 0
    }

    /// Rows of the picker data shown as buttons under the large one.
    private var gridRows: [Int] {
        let minutes = ConstantsAlerts.snoozeValueMinutes
        let defaultMinutes = minutes.indices.contains(defaultRow) ? minutes[defaultRow] : 0
        return family.gridSnoozeMinutes(defaultMinutes: defaultMinutes)
            .compactMap { minutes.firstIndex(of: $0) }
            .filter { picker.data.indices.contains($0) }
    }

    var body: some View {
        ZStack {
            ConstantsAppColors.background
                .ignoresSafeArea()
            LinearGradient(colors: [family.tint.opacity(0.35), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()

            if verticalSizeClass == .compact {
                // landscape iPhone: value and chart on the left, buttons on the right
                HStack(spacing: 20) {
                    reading
                    ScrollView { actions }
                        .frame(maxWidth: 340)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 12) {
                    reading
                    actions
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: 560)
            }
        }
        .task {
            // follow new readings while the alarm stays on screen
            while !Task.isCancelled {
                shown = snapshot()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { shown = snapshot() }
        }
        // a newer notification of the same alarm arrives with a newer reading
        .onReceive(model.$pickerViewData) { _ in
            shown = snapshot()
        }
        .sheet(isPresented: $showsCarbsEntry) {
            carbsEntry?({ showsCarbsEntry = false })
        }
    }

    /// Title, value and chart, centred in the room the buttons leave and scrolling when it is too small.
    private var reading: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: family.symbolName)
                        Text(picker.largePresentationTitle ?? picker.mainTitle ?? "")
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                    }
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(family.tint)
                    .accessibilityElement(children: .combine)

                    if let detail = picker.alarmDetail {
                        Text(detail)
                            .font(.headline)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 12) {
                        // A low alarm shows the number and its trend apart, the others keep them in one text.
                        Text(family == .low ? shown.glucose.numberText : shown.glucose.valueText)
                            .font(.system(size: 104, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.3)
                            .strikethrough(shown.glucose.valueHasStrikethrough, color: shown.glucose.valueColor)
                        if family == .low, !shown.glucose.arrowSymbols.isEmpty {
                            HStack(spacing: 2) {
                                ForEach(Array(shown.glucose.arrowSymbols.enumerated()), id: \.offset) { _, symbol in
                                    Image(systemName: symbol)
                                }
                            }
                            .font(.system(size: 40, weight: .bold))
                            .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(shown.glucose.valueColor)

                    HStack(spacing: 16) {
                        Text(joined(shown.glucose.minutesText, shown.glucose.minutesAgoText))
                            .foregroundStyle(shown.glucose.minutesColor)
                        Text(joined(shown.glucose.deltaText, shown.glucose.deltaUnitText))
                            .foregroundStyle(shown.glucose.deltaColor)
                    }
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                    if family == .low, let insulin = shown.insulinOnBoard {
                        HStack(spacing: 6) {
                            Image(systemName: GlucoseChartTreatmentStyle.bolusSymbol)
                                .font(.caption)
                                .foregroundStyle(ThemeColor.insulinOnBoard)
                            Text("\(Texts_SettingsView.careLinkActiveInsulin) \(insulin)")
                                .font(.headline)
                                .foregroundStyle(ConstantsAppColors.primaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(ThemeColor.insulinOnBoard.opacity(0.22), in: Capsule())
                        .accessibilityElement(children: .combine)
                    }

                    if shown.readingValues.count > 1 {
                        // the chart takes what the title and the value leave, within sensible limits
                        chart(height: min(220, max(120, geometry.size.height - (shown.insulinOnBoard == nil || family != .low ? 230 : 276))))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
    }

    private func chart(height: CGFloat) -> some View {
        let defaults = UserDefaults.standard

        return GlucoseChartView(glucoseChartType: .siriGlucoseIntent, bgReadingValues: shown.readingValues, bgReadingDates: shown.readingDates, isMgDl: defaults.bloodGlucoseUnitIsMgDl, urgentLowLimitInMgDl: defaults.urgentLowMarkValue, lowLimitInMgDl: defaults.lowMarkValue, highLimitInMgDl: defaults.highMarkValue, urgentHighLimitInMgDl: defaults.urgentHighMarkValue, liveActivityType: nil, hoursToShowScalingHours: AlarmScreenSnapshot.chartHours, glucoseCircleDiameterScalingHours: AlarmScreenSnapshot.chartHours, overrideChartHeight: Double(height), overrideChartWidth: nil, highContrast: nil)
            .experimentalPlots(.styleOnly(defaults.experimentalGlucoseChartStyle))
            .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if family == .low, carbsEntry != nil {
                Button {
                    showsCarbsEntry = true
                } label: {
                    Label(Texts_Alerts.logCarbs, systemImage: GlucoseChartTreatmentStyle.carbsSymbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .tint(ConstantsGlucoseChart.carbsTreatmentColor)
            }

            Button {
                snooze(row: defaultRow)
            } label: {
                VStack(spacing: 2) {
                    Text(Texts_Alerts.snooze)
                        .font(.title2.weight(.bold))
                    Text(picker.data[defaultRow])
                        .font(.title3)
                }
                .foregroundStyle(family.textOnTint)
                .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(family.tint)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(gridRows, id: \.self) { row in
                    Button {
                        snooze(row: row)
                    } label: {
                        gridLabel(picker.data[row])
                    }
                }

                Menu {
                    ForEach(picker.data.indices, id: \.self) { row in
                        Button(picker.data[row]) { snooze(row: row) }
                    }
                } label: {
                    gridLabel(Texts_Alerts.otherSnoozeTime)
                }
                .menuStyle(.button)
            }
            .buttonStyle(.bordered)
            .tint(ConstantsAppColors.toolbarNeutralAction)

            Button(action: close) {
                Text(Texts_Alerts.closeWithoutSnoozing)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func gridLabel(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 40)
    }

    private func joined(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func snooze(row: Int) {
        guard !answered else { return }
        answered = true
        picker.actionHandler(row)
        finish()
    }

    /// Same as Cancel of the picker: the sound stops and nothing is snoozed.
    private func close() {
        guard !answered else { return }
        answered = true
        picker.cancelHandler?()
        finish()
    }

    private func finish() {
        UserDefaults.standard.updateSnoozeStatus.toggle()
        dismiss()
    }
}
