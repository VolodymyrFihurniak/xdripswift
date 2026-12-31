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

    /// Returns the visible alarm rows for a section.
    /// If the first alarm for a kind is disabled, only its disabled summary row is shown.
    func rows(for section: AlertsSettingsSection) -> [AlertEntry] {
        if let firstEntry = section.entries.first, firstEntry.isDisabled {
            return Array(section.entries.prefix(1))
        }

        return section.entries
    }

    /// Returns the section title for an alert kind.
    /// Urgent alert kinds include an exclamation marker in the section header.
    func title(for alertKind: AlertKind) -> String {
        (alertKind.alertUrgencyType() == .urgent ? "\u{2757}" : "") + alertKind.configurationTitle()
    }

    /// Builds the edit request for the selected alarm row.
    /// Adjacent alarms define the allowed start-time range.
    func editData(section: AlertsSettingsSection, row: Int) -> AlertEntryEditRequest {
        var minimumStart: Int16 = 0
        if row > 0 {
            minimumStart = section.entries[row - 1].start + 1
        }

        var maximumStart: Int16 = 24 * 60 - 1
        if row < section.entries.count - 1 {
            maximumStart = section.entries[row + 1].start - 1
        }

        return AlertEntryEditRequest(
            alertEntry: section.entries[row],
            minimumStart: minimumStart,
            maximumStart: maximumStart
        )
    }
}

struct AlertEntryEditRequest {
    let alertEntry: AlertEntry
    let minimumStart: Int16
    let maximumStart: Int16
}

struct AlertsSettingsView: View {
    @ObservedObject var viewModel: AlertsSettingsViewModel

    let openAlertEntry: (AlertEntryEditRequest) -> Void

    var body: some View {
        List {
            ForEach(viewModel.sections) { section in
                Section(viewModel.title(for: section.alertKind)) {
                    let rows = viewModel.rows(for: section)
                    ForEach(Array(rows.enumerated()), id: \.element.objectID) { row, alertEntry in
                        AlertEntrySummaryRow(
                            alertEntry: alertEntry,
                            action: {
                                openAlertEntry(viewModel.editData(section: section, row: row))
                            }
                        )
                    }
                }
            }
        }
        .id(viewModel.reloadToken)
        .settingsListStyle(title: Texts_Alerts.alertsScreenTitle, titleDisplayMode: .inline)
    }
}

private struct AlertEntrySummaryRow: View {
    let alertEntry: AlertEntry
    let action: () -> Void

    var body: some View {
        SettingsStaticRowView(
            title: title,
            detail: nil,
            isEnabled: true,
            showsDisclosure: true,
            titleColor: alertEntry.isDisabled ? Color(.colorTertiary) : nil,
            action: action
        )
    }

    /// Builds the summary text shown in the alarm list.
    /// Combines start time, values, trigger values and alert type name into one title.
    private var title: String {
        guard !alertEntry.isDisabled else {
            return ConstantsAlerts.disabledAlertSymbol + " " + Texts_Common.disabled
        }

        guard let alertKind = AlertKind(rawValue: Int(alertEntry.alertkind)) else {
            return ""
        }

        let separator = " \u{00B7} "
        var text = ""

        if alertKind.supportsAlertSchedules() {
            text = Int(alertEntry.start).convertMinutesToTimeAsString()
            text += separator
        }

        if alertEntry.alertType.enabled && alertKind.needsAlertValue() {
            if alertKind.valueIsABgValue() {
                text += Double(alertEntry.value).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
            } else if alertKind.isTransmitterBatteryAlert {
                // Show Dexcom values in real mV, but keep the compact list row free of the repeated
                // mV suffix. The editor still names the unit where it matters while changing the
                // threshold. Percentage batteries retain their familiar % suffix.
                text += alertKind.displayedAlertValue(fromStoredValue: Int(alertEntry.value)).description
                if alertKind == .batterylow {
                    let unit = alertKind.valueUnitText(transmitterType: UserDefaults.standard.cgmTransmitterType)
                    if !unit.isEmpty {
                        text += " " + unit
                    }
                }
            } else {
                text += alertEntry.value.description
            }

            if alertKind.needsAlertTriggerValue() {
                switch alertKind {
                case .fastdrop:
                    text += " (<"
                case .fastrise:
                    text += " (>"
                default:
                    break
                }

                text += alertKind.valueIsABgValue()
                    ? Double(alertEntry.triggerValue).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
                    : alertEntry.triggerValue.description
                text += ")"
            }

            text += separator
        }

        text += alertEntry.alertType.name + (alertEntry.alertType.enabled ? "" : ConstantsAlerts.disabledAlertSymbolStringToAppend)

        return text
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

    let minimumStart: Int16
    let maximumStart: Int16
    let mode: AlertEntryEditorMode

    private let original: AlertEntrySnapshot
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
            self.original = AlertEntrySnapshot(
                isDisabled: alertEntry.isDisabled,
                start: alertEntry.start,
                value: alertEntry.value,
                triggerValue: alertEntry.triggerValue,
                alertKind: alertEntry.alertkind,
                alertTypeID: alertEntry.alertType.objectID
            )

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

    /// Returns the navigation title for the editor.
    /// Existing alarms use just the alert name. New alarms include the Add prefix.
    var title: String {
        switch mode {
        case .edit:
            return alertKindValue.configurationTitle()
        case .new:
            return Texts_Common.add + " " + alertKindValue.configurationTitle()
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

        return !hasChanges
    }

    /// Event-driven alarms always have one all-day entry, so schedule add/delete controls are hidden.
    var showsScheduleActions: Bool {
        return alertKindValue.supportsAlertSchedules()
    }

    /// Writes the editor values back to Core Data or creates a new AlertEntry.
    /// Missed-reading alarms still toggle the existing UserDefaults flag used by
    /// the rest of the app.
    func save() {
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

        close()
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

    private var alertKindValue: AlertKind {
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

/// Why a test alarm does not sound as asked.
struct AlarmTestMessage: Identifiable {
    let id = UUID()
    let text: String

    init?(_ outcome: AlarmTestOutcome) {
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
                ForEach(viewModel.rows, id: \.rawValue) { setting in
                    row(for: setting)
                }
            }
            if viewModel.canTest {
                Section {
                    testAlarmButton
                }
            }
        }
        .settingsListStyle(title: viewModel.title, titleDisplayMode: .inline)
        // Only replace Back while the draft differs from the original. Hiding the native
        // button also prevents a swipe or its history menu from silently discarding edits.
        // Child pickers keep their normal navigation and return to this same draft.
        .navigationBarBackButtonHidden(viewModel.hasChanges)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if viewModel.showsScheduleActions {
                    Button {
                        if let mode = viewModel.newAlertMode() {
                            openNewAlert(mode)
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .tint(ConstantsAppColors.toolbarAction)
                    .disabled(!viewModel.canAdd)
                }

                Button(Texts_Common.Ok, action: viewModel.save)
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

                if viewModel.showsScheduleActions {
                    Button(role: .destructive, action: viewModel.requestDelete) {
                        Image(systemName: "trash")
                    }
                    .tint(ConstantsAppColors.toolbarDestructiveAction)
                    .disabled(!viewModel.canDelete)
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

    private var testAlarmButton: some View {
        Button(Texts_Alerts.testAlarm) { showsTestChoices = true }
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
    /// Toggle rows update editor state directly. Value rows open the pushed
    /// shared Settings editors.
    @ViewBuilder
    private func row(for setting: AlertEntryEditorSetting) -> some View {
        switch setting {
        case .isDisabled:
            Toggle(isOn: Binding(
                get: { !viewModel.isDisabled },
                set: { viewModel.isDisabled = !$0 }
            )) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: viewModel.detail(for: setting), isEnabled: true)
            }
            .tint(.green)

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
        inputs.snoozeAllUntil = UserDefaults.standard.snoozeAllAlertsUntilDate
        inputs.now = Date()
        return inputs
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
    private var inputs = AlarmReliabilityInputs()

    @MainActor func refresh() async {
        let result = await AlarmReliabilityProbe.refresh()
        inputs = result.inputs
        policy = result.inputs.interruptionPolicy
        systemAlarmAuthorization = result.inputs.systemAlarmAuthorization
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

    private var attentionItems: [AlarmReliabilityItem] { model.items.filter { $0.needsAttention } }
    private var tipItems: [AlarmReliabilityItem] { model.items.filter { $0.status == .info } }
    private var readyItems: [AlarmReliabilityItem] { model.items.filter { $0.status == .ready } }

    var body: some View {
        Form {
            Section {
                hero
            }
            if !attentionItems.isEmpty {
                Section(header: Text(AlarmReliabilityTexts.text("section.attention", "Needs attention"))) {
                    ForEach(attentionItems) { item in itemRow(item) }
                }
            }
            if !tipItems.isEmpty {
                Section(header: Text(AlarmReliabilityTexts.text("section.tips", "Good to know"))) {
                    ForEach(tipItems) { item in itemRow(item) }
                }
            }
            if !readyItems.isEmpty {
                Section(header: Text(AlarmReliabilityTexts.text("section.ready", "In order"))) {
                    ForEach(readyItems) { item in itemRow(item) }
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
    }

    private var hero: some View {
        let attention = attentionItems.count
        return HStack(alignment: .top, spacing: 12) {
            if !model.loaded {
                ProgressView()
                    .frame(width: 28)
            } else {
                Image(systemName: attention == 0 ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.title2)
                    .foregroundStyle(attention == 0 ? ConstantsAppColors.normal : ConstantsAppColors.caution)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(!model.loaded
                     ? AlarmReliabilityTexts.text("hero.checking", "Checking")
                     : (attention == 0
                        ? AlarmReliabilityTexts.text("hero.ready", "Alarms should reach you")
                        : AlarmReliabilityTexts.text("hero.attention", "Something may keep alarms from reaching you")))
                    .font(.headline)
                if model.loaded {
                    Text(attention == 0
                         ? AlarmReliabilityTexts.text("hero.readyDetail", "Everything the app can check is in order. iOS does not tell it which Focus is on, so read the note about Focus below.")
                         : AlarmReliabilityTexts.text("hero.attentionDetail", "Fix the items under Needs attention, then come back: this screen checks again when you return to the app."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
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
        case .openNotificationSettings, .openAppSettings: return AlarmReliabilityTexts.text("action.openSettings", "Open Settings")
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
