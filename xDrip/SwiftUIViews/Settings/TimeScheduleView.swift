//
//  TimeScheduleView.swift
//  xdrip
//
//  Created by Paul Plant on 22/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Combine
import SwiftUI
import UIKit

// Schedule editor used by Settings options that store one or more daily times.
final class TimeScheduleViewModel: ObservableObject {
    @Published var schedule: [Int]
    @Published var datePicker: SettingsDatePickerContent?
    @Published var deleteConfirmation: TimeScheduleDeleteConfirmation?

    let serviceName: String

    private let timeSchedule: TimeSchedule

    /// Loads the stored schedule and adds the generated midnight row that is shown
    /// in the UI but is not written back to storage.
    init(timeSchedule: TimeSchedule) {
        self.timeSchedule = timeSchedule
        self.schedule = [0] + timeSchedule.getSchedule()
        self.serviceName = timeSchedule.serviceName()
    }

    /// Starts the add flow at the end of the current schedule.
    /// The first possible time is one minute after the last stored transition.
    func addScheduleEntry() {
        guard let minimumStart = schedule.last else { return }

        showTimePicker(
            minimumStart: minimumStart,
            maximumStart: 1440,
            indexInSchedule: nil
        )
    }

    /// Opens the pushed time picker for an existing transition.
    /// The neighbouring schedule entries define the allowed time range so the
    /// schedule stays ordered and valid.
    func editScheduleEntry(at index: Int) {
        guard index > 0, index < schedule.count else { return }

        showTimePicker(
            minimumStart: schedule[index - 1],
            maximumStart: index == schedule.count - 1 ? 1440 : schedule[index + 1],
            indexInSchedule: index
        )
    }

    /// Deletes a transition and immediately stores the updated schedule.
    /// The midnight entry is generated for display and is never deleted.
    func deleteScheduleEntry(at index: Int) {
        guard index > 0, index < schedule.count else { return }

        schedule.remove(at: index)
        storeSchedule()
    }

    /// Builds the shared pushed date picker content for adding or editing a
    /// schedule transition with the required limits and save/delete behavior.
    private func showTimePicker(minimumStart: Int, maximumStart: Int, indexInSchedule: Int?) {
        let midnight = Date().toMidnight()
        let selectedMinutes = indexInSchedule.map { schedule[$0] } ?? minimumStart + 1
        let indexNewOrUpdatedSchedule = indexInSchedule ?? schedule.count
        let subtitle = Texts_SettingsView.editScheduleTimePickerSubtitle + " " +
            (indexNewOrUpdatedSchedule % 2 == 0
                ? Texts_Common.off + " -> " + Texts_Common.on
                : Texts_Common.on + " -> " + Texts_Common.off)

        datePicker = SettingsDatePickerContent(
            title: nil,
            subtitle: subtitle,
            mode: .time,
            date: Date(timeInterval: TimeInterval(Double(selectedMinutes) * 60.0), since: midnight),
            minimumDate: Date(timeInterval: TimeInterval(Double(minimumStart + 1) * 60.0), since: midnight),
            maximumDate: Date(timeInterval: TimeInterval(Double(maximumStart - 1) * 60.0), since: midnight),
            okTitle: Texts_Common.Ok,
            cancelTitle: indexInSchedule == nil ? Texts_Common.Cancel : Texts_Common.delete,
            ok: { [weak self] newDate in
                self?.store(newDate: newDate, at: indexInSchedule)
            },
            cancel: { [weak self] in
                guard let indexInSchedule else { return }

                self?.deleteConfirmation = TimeScheduleDeleteConfirmation(index: indexInSchedule)
            }
        )
    }

    /// Inserts or updates the selected transition time before writing the schedule
    /// back through the existing TimeSchedule object.
    private func store(newDate: Date, at indexInSchedule: Int?) {
        if let indexInSchedule {
            schedule[indexInSchedule] = newDate.minutesSinceMidNightLocalTime()
        } else {
            schedule.append(newDate.minutesSinceMidNightLocalTime())
        }

        storeSchedule()
    }

    /// Stores the user-editable schedule without the generated midnight row.
    /// TimeSchedule owns the actual UserDefaults key and formatting.
    private func storeSchedule() {
        if schedule.count > 1 {
            timeSchedule.storeSchedule(schedule: Array(schedule[1..<schedule.count]))
        } else {
            timeSchedule.storeSchedule(schedule: [])
        }
    }
}

/// A day from midnight to midnight with the hours a schedule is on. The edges can be dragged.
struct DayScheduleStrip: View {
    let timeSchedule: TimeSchedule

    /// Minutes at which the schedule changes. It is on from midnight to the first one.
    @State private var entries: [Int] = []

    /// Dragged edges stop at these steps and keep one of them from their neighbours.
    private static let step = 5
    private static let day = 24 * 60

    /// The place an edge may take between its neighbours.
    static func moved(_ entries: [Int], index: Int, to minute: Int) -> Int {
        let lower = (index == 0 ? 0 : entries[index - 1]) + 1
        let upper = (index == entries.count - 1 ? day : entries[index + 1]) - 1
        let rounded = Int((Double(minute) / Double(step)).rounded()) * step
        return min(max(rounded, lower), max(upper, lower))
    }

    /// The parts of the day when the schedule is on.
    static func ranges(_ entries: [Int]) -> [Range<Int>] {
        let edges = [0] + entries.map { min(max($0, 0), day) } + [day]
        return stride(from: 0, to: edges.count - 1, by: 2).compactMap { edges[$0] < edges[$0 + 1] ? edges[$0] ..< edges[$0 + 1] : nil }
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width - 24
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ConstantsAppColors.tertiaryText.opacity(0.25))
                        .frame(height: 12)
                        .padding(.horizontal, 12)
                    ForEach(Self.ranges(entries), id: \.lowerBound) { range in
                        Capsule()
                            .fill(ConstantsAppColors.accent)
                            .frame(width: max(width * CGFloat(range.count) / CGFloat(Self.day), 3), height: 12)
                            .offset(x: 12 + width * CGFloat(range.lowerBound) / CGFloat(Self.day))
                    }
                    ForEach(entries.indices, id: \.self) { index in
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().strokeBorder(ConstantsAppColors.accent, lineWidth: 3))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle().inset(by: -10))
                            .offset(x: width * CGFloat(entries[index]) / CGFloat(Self.day))
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("dayStrip"))
                                    .onChanged { value in
                                        let minute = Int((value.location.x - 12) / max(width, 1) * CGFloat(Self.day))
                                        entries[index] = Self.moved(entries, index: index, to: minute)
                                    }
                                    .onEnded { _ in timeSchedule.storeSchedule(schedule: entries) }
                            )
                            .accessibilityElement()
                            .accessibilityLabel(index % 2 == 0 ? Texts_Common.off : Texts_Common.on)
                            .accessibilityValue(entries[index].convertMinutesToTimeAsString())
                            .accessibilityAdjustableAction { direction in
                                let change = direction == .increment ? 15 : -15
                                entries[index] = Self.moved(entries, index: index, to: entries[index] + change)
                                timeSchedule.storeSchedule(schedule: entries)
                            }
                    }
                }
                .frame(maxHeight: .infinity)
                .coordinateSpace(name: "dayStrip")
            }
            .frame(height: 34)
            HStack {
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    Text("\(hour):00")
                    if hour != 24 { Spacer(minLength: 0) }
                }
            }
            .font(.caption2)
            .foregroundStyle(ConstantsAppColors.secondaryText)
            .accessibilityHidden(true)
            Text(entries.isEmpty
                 ? SettingsPageTexts.text("schedule.allDay", "All day. Add the times when it switches below.")
                 : Self.ranges(entries).map { $0.lowerBound.convertMinutesToTimeAsString() + "–" + ($0.upperBound % Self.day).convertMinutesToTimeAsString() }
                    .joined(separator: ", "))
                .font(.footnote)
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .onAppear { entries = timeSchedule.getSchedule() }
    }
}

struct TimeScheduleDeleteConfirmation: Identifiable {
    let id = UUID()
    let index: Int
}

struct TimeScheduleView: View {
    @StateObject private var viewModel: TimeScheduleViewModel

    /// Owns the schedule view model for the lifetime of the pushed editor screen.
    init(timeSchedule: TimeSchedule) {
        _viewModel = StateObject(wrappedValue: TimeScheduleViewModel(timeSchedule: timeSchedule))
    }

    var body: some View {
        List {
            Section {
                ForEach(viewModel.schedule.indices, id: \.self) { index in
                    SettingsStaticRowView(
                        title: viewModel.schedule[index].convertMinutesToTimeAsString(),
                        detail: index % 2 == 0 ? Texts_Common.on : Texts_Common.off,
                        isEnabled: index != 0,
                        showsDisclosure: index != 0,
                        action: { viewModel.editScheduleEntry(at: index) }
                    )
                }
            }
        }
        .settingsListStyle(title: Texts_SettingsView.timeScheduleViewTitle, titleDisplayMode: .inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: viewModel.addScheduleEntry) {
                    Image(systemName: "plus")
                }
                .tint(ConstantsAppColors.toolbarAction)
            }
        }
        .settingsPushPresentation(datePicker: $viewModel.datePicker)
        .alert(item: $viewModel.deleteConfirmation) { confirmation in
            Alert(
                title: Text(Texts_Common.delete + " ?"),
                primaryButton: .destructive(Text(Texts_Common.delete)) {
                    viewModel.deleteScheduleEntry(at: confirmation.index)
                },
                secondaryButton: .cancel()
            )
        }
    }
}

struct SettingsDatePickerView: View {
    @State private var selectedDate: Date
    @State private var didComplete = false

    let datePicker: SettingsDatePickerContent
    let close: () -> Void
    private let initialDate: Date

    /// Starts the picker on the date supplied by the calling Settings row.
    init(datePicker: SettingsDatePickerContent, close: @escaping () -> Void) {
        self.datePicker = datePicker
        self.close = close
        self.initialDate = datePicker.date
        _selectedDate = State(initialValue: datePicker.date)
    }

    var body: some View {
        Form {
            if let subtitle = datePicker.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .foregroundStyle(Color(.colorSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            DatePicker(
                datePicker.title ?? "",
                selection: selectionBinding,
                displayedComponents: datePicker.mode == .time ? .hourAndMinute : .date
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(datePicker.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if datePicker.cancelTitle != Texts_Common.Cancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(datePicker.cancelTitle) {
                        didComplete = true
                        datePicker.cancel?()
                        close()
                    }
                    .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button(datePicker.okTitle) {
                    didComplete = true
                    datePicker.ok(selectedDate)
                    close()
                }
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(selectedDate == initialDate)
            }
        }
        .onDisappear {
            guard !didComplete, datePicker.cancelTitle == Texts_Common.Cancel else { return }

            datePicker.cancel?()
        }
    }

    /// Clamps the picker selection to the valid range supplied by the calling row.
    /// SwiftUI's wheel picker can briefly move outside the requested limits, so the
    /// binding corrects that before the value is stored.
    private var selectionBinding: Binding<Date> {
        Binding {
            selectedDate
        } set: { newDate in
            if let minimumDate = datePicker.minimumDate, newDate < minimumDate {
                selectedDate = minimumDate
            } else if let maximumDate = datePicker.maximumDate, newDate > maximumDate {
                selectedDate = maximumDate
            } else {
                selectedDate = newDate
            }
        }
    }
}

// MARK: - Appearance (Settings > Appearance)

enum AppearanceText {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("appearance." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }

    static var title: String { text("title", "Appearance") }

    static func name(_ theme: AppearanceTheme) -> String {
        theme == .light ? text("light", "Light") : text("dark", "Dark")
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Dark until 07:00", or just the name of the look when the schedule never changes it.
    static func current(_ configuration: AppearanceConfiguration, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let theme = AppearancePolicy.theme(for: configuration, at: now, calendar: calendar) else { return nil }
        guard configuration.isAutomatic,
              let change = AppearancePolicy.nextChange(for: configuration, after: now, calendar: calendar) else { return name(theme) }
        return String(format: text("until", "%1$@ until %2$@"), name(theme), time(change.date))
    }
}

/// What the row in Settings shows next to "Appearance".
enum AppearanceSettings {
    static var summary: String {
        let configuration = AppearanceStore(defaults: .standard).configuration
        if configuration.followsSystem { return AppearanceText.text("sameAsIPhone", "Same as iPhone") }
        if configuration.isAutomatic { return AppearanceText.text("scheduled", "Scheduled") }
        return AppearanceText.name(configuration.theme)
    }
}

/// The Appearance screen: the two looks, Automatic by schedule, and "as the iPhone".
final class AppearanceSettingsProvider: SettingsNativeSectionProvider {
    enum Group { case theme, automatic, system }
    private let group: Group
    private var reload: () -> Void = {}

    init(group: Group) { self.group = group }

    static var screen: SettingsScreen {
        SettingsScreen(title: AppearanceText.title, providers: {
            [AppearanceSettingsProvider(group: .theme), AppearanceSettingsProvider(group: .automatic), AppearanceSettingsProvider(group: .system)]
        })
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        let configuration = AppearanceStore(defaults: .standard).configuration
        let reload = self.reload
        switch group {
        case .theme:
            return [
                SettingsRow(id: "appearance.theme", title: AppearanceText.title, accessory: .none, control: .custom(content: {
                    AnyView(AppearanceThumbnailsView(configuration: configuration, now: Date(), reload: reload))
                }))
            ]
        case .automatic:
            return [
                SettingsRow(id: "appearance.automatic", title: AppearanceText.text("automatic", "Automatic"),
                            control: .toggle(isOn: { AppearanceStore(defaults: .standard).configuration.isAutomatic },
                                             setIsOn: { isOn in MainActor.assumeIsolated { AppearanceActions.setAutomatic(isOn) } }),
                            reloadScope: .all),
                SettingsRow(id: "appearance.options", title: AppearanceText.text("options", "Options"),
                            detail: AppearanceText.current(configuration), isVisible: configuration.isAutomatic,
                            action: .settingsScreen { AppearanceScheduleSettingsProvider.screen })
            ]
        case .system:
            return [
                SettingsRow(id: "appearance.system", title: AppearanceText.text("sameAsIPhoneToggle", "Always like the iPhone"),
                            control: .toggle(isOn: { AppearanceStore(defaults: .standard).configuration.followsSystem },
                                             setIsOn: { isOn in MainActor.assumeIsolated { AppearanceActions.setFollowsSystem(isOn) } }),
                            reloadScope: .all)
            ]
        }
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        switch group {
        case .theme: return AppearanceText.text("widgetsFooter", "Widgets, the Live Activity and Apple Watch stay dark.")
        case .automatic: return AppearanceText.text("automaticFooter", "Switches between light and dark by time.")
        case .system: return AppearanceText.text("systemFooter", "Follows Display & Brightness in the iPhone's Settings.")
        }
    }

    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { row(at: index)?.detail }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { row(at: index)?.isEnabled ?? false }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
    func storeSectionReloadClosure(sectionReloadClosure: @escaping (() -> Void)) { reload = sectionReloadClosure }
}

/// The schedule of Automatic: sunset to sunrise, or hours of your own.
final class AppearanceScheduleSettingsProvider: SettingsNativeSectionProvider {
    enum Group { case kind, hours }
    private let group: Group
    private var reload: () -> Void = {}

    init(group: Group) { self.group = group }

    static var screen: SettingsScreen {
        SettingsScreen(title: AppearanceText.text("schedule", "Schedule"), providers: {
            [AppearanceScheduleSettingsProvider(group: .kind), AppearanceScheduleSettingsProvider(group: .hours)]
        })
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        let configuration = AppearanceStore(defaults: .standard).configuration
        let reload = self.reload
        switch group {
        case .kind:
            return [AppearanceScheduleKind.sunsetToSunrise, .custom].map { kind in
                let title = kind == .custom ? AppearanceText.text("customHours", "Custom schedule")
                    : AppearanceText.text("sunsetToSunrise", "Sunset to sunrise")
                return SettingsRow(id: "appearance.schedule." + kind.rawValue, title: title, accessory: .none, control: .custom(content: {
                    AnyView(AppearanceChoiceRow(title: title, isSelected: configuration.scheduleKind == kind, reload: reload) {
                        AppearanceActions.setScheduleKind(kind)
                    })
                }))
            }
        case .hours:
            var rows: [SettingsRow] = []
            if configuration.scheduleKind == .sunsetToSunrise {
                rows.append(SettingsRow(id: "appearance.schedule.sun", title: AppearanceText.text("sunsetToSunrise", "Sunset to sunrise"),
                                        accessory: .none, control: .custom(content: {
                    AnyView(AppearanceSunRow(configuration: configuration, reload: reload))
                })))
            }
            // Without a place the custom hours are in use, so they stay editable.
            if !configuration.usesSunTimes {
                rows.append(timeRow(id: "appearance.schedule.lightFrom", title: AppearanceText.text("lightFrom", "Light from"),
                                    minutes: configuration.lightStartMinutes, reload: reload) { $0.lightStartMinutes = $1 })
                rows.append(timeRow(id: "appearance.schedule.darkFrom", title: AppearanceText.text("darkFrom", "Dark from"),
                                    minutes: configuration.darkStartMinutes, reload: reload) { $0.darkStartMinutes = $1 })
            }
            return rows
        }
    }

    private func timeRow(id: String, title: String, minutes: Int, reload: @escaping () -> Void,
                         set: @escaping (inout AppearanceConfiguration, Int) -> Void) -> SettingsRow {
        SettingsRow(id: id, title: title, accessory: .none, control: .custom(content: {
            AnyView(AppearanceTimeRow(title: title, minutes: minutes, reload: reload) { value in
                AppearanceActions.update { configuration in
                    set(&configuration, value)
                    configuration.clearOverride()
                }
            })
        }))
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        guard group == .hours, AppearanceStore(defaults: .standard).configuration.scheduleKind == .sunsetToSunrise else { return nil }
        return AppearanceText.text("sunFooter", "The place is used only to work out sunrise and sunset, and stays on this iPhone.")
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
    func storeSectionReloadClosure(sectionReloadClosure: @escaping (() -> Void)) { reload = sectionReloadClosure }
}

/// The changes made on the two screens.
@MainActor enum AppearanceActions {
    static func update(_ change: (inout AppearanceConfiguration) -> Void) {
        AppearanceController.shared.update(change)
    }

    static func select(_ theme: AppearanceTheme) {
        update { $0.select(theme, at: Date(), calendar: .current) }
    }

    static func setAutomatic(_ isOn: Bool) {
        let shown = AppearanceController.shared.shownTheme
        update { $0.setAutomatic(isOn, shown: shown) }
    }

    static func setFollowsSystem(_ isOn: Bool) {
        let shown = AppearanceController.shared.shownTheme
        update { $0.setFollowsSystem(isOn, shown: shown) }
    }

    static func setScheduleKind(_ kind: AppearanceScheduleKind) {
        update {
            $0.scheduleKind = kind
            $0.clearOverride()
        }
        if kind == .sunsetToSunrise {
            AppearanceLocator.shared.locate()
        }
    }
}

private extension View {
    /// Rebuilds the rows after a change, including one made by the schedule while the screen is open.
    func reloadsOnAppearanceChange(_ reload: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .appearanceDidChange).receive(on: RunLoop.main)) { _ in reload() }
    }
}

/// Two small screens, one light and one dark, with the current look ticked.
private struct AppearanceThumbnailsView: View {
    let configuration: AppearanceConfiguration
    let now: Date
    let reload: () -> Void

    var body: some View {
        let shown = AppearancePolicy.theme(for: configuration, at: now, calendar: .current) ?? AppearanceController.shared.shownTheme
        HStack(spacing: 0) {
            ForEach([AppearanceTheme.light, .dark], id: \.self) { theme in
                Button {
                    AppearanceActions.select(theme)
                } label: {
                    VStack(spacing: 8) {
                        AppearancePreview(theme: theme)
                        Text(AppearanceText.name(theme))
                            .font(.subheadline)
                            .foregroundStyle(ConstantsAppColors.primaryText)
                        Image(systemName: theme == shown ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(theme == shown ? ConstantsAppColors.accent : ConstantsAppColors.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(theme == shown ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .reloadsOnAppearanceChange(reload)
    }
}

/// A miniature Home screen drawn in one look.
private struct AppearancePreview: View {
    let theme: AppearanceTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(UserDefaults.standard.bloodGlucoseUnitIsMgDl ? "104" : 5.8.formatted(.number.precision(.fractionLength(1))))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ThemeColor.normal)
            ZStack {
                Rectangle()
                    .fill(ThemeColor.normal.opacity(0.12))
                    .frame(height: 20)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 28))
                    for point in [(12, 24), (24, 26), (36, 16), (48, 14), (60, 20), (68, 18)] {
                        path.addLine(to: CGPoint(x: point.0, y: point.1))
                    }
                }
                .stroke(ThemeColor.normal, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 68, height: 40)
            RoundedRectangle(cornerRadius: 4)
                .fill(ThemeColor.card)
                .frame(width: 68, height: 24)
        }
        .frame(width: 84, height: 128)
        .background(ThemeColor.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ThemeColor.ink.opacity(0.25)))
        .environment(\.colorScheme, theme == .light ? .light : .dark)
        .accessibilityHidden(true)
    }
}

private struct AppearanceChoiceRow: View {
    let title: String
    let isSelected: Bool
    let reload: () -> Void
    let select: @MainActor () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                Text(title).foregroundStyle(ConstantsAppColors.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(ConstantsAppColors.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .reloadsOnAppearanceChange(reload)
    }
}

private struct AppearanceTimeRow: View {
    let title: String
    let minutes: Int
    let reload: () -> Void
    let set: @MainActor (Int) -> Void

    var body: some View {
        DatePicker(title, selection: Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let components = Calendar.current.dateComponents([.hour, .minute], from: date)
            set((components.hour ?? 0) * 60 + (components.minute ?? 0))
        }, displayedComponents: .hourAndMinute)
        .reloadsOnAppearanceChange(reload)
    }
}

/// Today's sunrise and sunset, or why they are not known.
private struct AppearanceSunRow: View {
    let configuration: AppearanceConfiguration
    let reload: () -> Void

    var body: some View {
        content
            .reloadsOnAppearanceChange(reload)
    }

    @ViewBuilder private var content: some View {
        if let location = configuration.location {
            let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
            switch SolarTimes.day(containing: noon, location: location) {
            case .normal(let sunrise, let sunset):
                VStack(spacing: 8) {
                    LabeledContent(AppearanceText.text("sunrise", "Sunrise"), value: AppearanceText.time(sunrise))
                    LabeledContent(AppearanceText.text("sunset", "Sunset"), value: AppearanceText.time(sunset))
                }
            case .alwaysUp, .alwaysDown:
                Text(AppearanceText.text("noSunTimes", "No sunrise or sunset today."))
            }
        } else if AppearanceLocator.shared.isDenied {
            VStack(alignment: .leading, spacing: 8) {
                Text(AppearanceText.text("locationDenied", "Location access is off. The custom hours are used."))
                Button(AppearanceText.text("openSettings", "Open iPhone Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderless)
            }
        } else {
            Text(AppearanceText.text("locationPending", "Looking for your location. Until then the custom hours are used."))
                .onAppear { AppearanceLocator.shared.locate() }
        }
    }
}
