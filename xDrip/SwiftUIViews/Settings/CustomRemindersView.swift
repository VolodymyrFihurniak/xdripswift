//
//  CustomRemindersView.swift
//  xdrip
//
//  Settings > Alerts and notifications > Reminders: the person's own recurring reminders and one-off reminders
//  (CustomReminders.swift, docs/custom-reminders.md). Port of xDrip+ `Reminders.java` (list, swipe actions, editor).
//

import Combine
import SwiftUI

/// The row of Alerts and notifications that opens the reminders.
struct CustomRemindersSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: CustomReminderTexts.text("title", "Reminders"),
                       introduction: { CustomReminderTexts.text("introduction", "Your own reminders: change an infusion set or a pen needle, order sensors, anything you name. Each one comes back every few hours, days or weeks until you answer it.") },
                       providers: { [CustomRemindersSettingsProvider()] })
    }

    /// Shown on the Alerts and notifications row: how many reminders are on.
    static func summary() -> String? {
        let count = CustomReminderStore.shared.reminders.filter { $0.enabled }.count
        return count == 0 ? nil : String(count)
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        CustomReminderTexts.text("footer", "A reminder is a notification, so it comes when the app is closed. When it needs an answer it comes again 10, 30, 60, 100 and 150 minutes later until you tap Done or Snooze on it. Reminders marked \"just a chime\" do not wait for an answer.")
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "reminders.list", title: CustomReminderTexts.text("title", "Reminders"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                CustomRemindersView()
                            } label: {
                                LabeledContent(CustomReminderTexts.text("listRow", "Your reminders"),
                                               value: CustomRemindersSettingsProvider.summary() ?? Texts_Common.off)
                            })
                        })),
            SettingsRow(id: "reminders.morningSummary", title: CustomReminderTexts.text("summary.row", "Morning summary of the night"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                MorningSummaryView()
                            } label: {
                                LabeledContent(CustomReminderTexts.text("summary.row", "Morning summary of the night"),
                                               value: MorningSummarySettings.load().rowValue)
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

// MARK: - Morning summary

/// The settings of the morning summary of the night (`MorningSummaryScheduler` in CustomReminders.swift).
struct MorningSummaryView: View {
    @State private var settings = MorningSummarySettings.load()

    var body: some View {
        Form {
            Section {
                Toggle(CustomReminderTexts.text("summary.enable", "Send a summary"), isOn: binding(\.enabled))
                if settings.enabled {
                    DatePicker(CustomReminderTexts.text("summary.nightStart", "Night starts"),
                               selection: timeBinding(\.nightStartMinutes), displayedComponents: .hourAndMinute)
                    DatePicker(CustomReminderTexts.text("summary.send", "Send at"),
                               selection: timeBinding(\.sendMinutes), displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text(CustomReminderTexts.text("summary.footer", "A silent notification about the night, kept up to date with every reading."))
            }
        }
        .navigationTitle(CustomReminderTexts.text("summary.row", "Morning summary of the night"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ keyPath: WritableKeyPath<MorningSummarySettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            settings[keyPath: keyPath] = value
            save()
        })
    }

    private func timeBinding(_ keyPath: WritableKeyPath<MorningSummarySettings, Int>) -> Binding<Date> {
        Binding(get: { MorningSummarySettings.timeOfDay(settings[keyPath: keyPath]) }, set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            settings[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            save()
        })
    }

    private func save() {
        settings.save()
        MorningSummaryScheduler.shared.settingsChanged()
    }
}

// MARK: - Wording

enum CustomReminderFormat {
    /// "3 days", "1 hour", "2 weeks" in the person's language.
    static func durationText(_ period: TimeInterval) -> String {
        let split = CustomReminderUnit.split(period)
        var components = DateComponents()
        switch split.unit {
        case .minutes: components.minute = split.value
        case .hours: components.hour = split.value
        case .days: components.day = split.value
        case .weeks: components.weekOfMonth = split.value
        }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [split.unit.calendarUnit]
        formatter.maximumUnitCount = 1
        return formatter.string(from: components) ?? String(split.value)
    }

    /// A time today, or a date and time on another day.
    static func timeText(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    static func relativeText(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// xDrip+'s second line: completed, snoozed, due in ..., or due since.
    static func dueText(_ reminder: CustomReminder, now: Date) -> String {
        if !reminder.enabled { return CustomReminderTexts.text("completed", "Completed") }
        if let snoozed = reminder.snoozedUntil, snoozed > now {
            let format = reminder.nextDue <= now
                ? CustomReminderTexts.text("snoozedUntil", "Snoozed until %@")
                : CustomReminderTexts.text("postponedUntil", "Postponed until %@")
            return String(format: format, timeText(snoozed, now: now))
        }
        if reminder.nextDue > now {
            return String(format: CustomReminderTexts.text("dueIn", "Due %@"), relativeText(reminder.nextDue, now: now))
        }
        return String(format: CustomReminderTexts.text("dueSince", "Due since %@"), timeText(reminder.nextDue, now: now))
    }

    static func repeatText(_ reminder: CustomReminder) -> String? {
        var parts: [String] = []
        if reminder.repeating {
            parts.append(String(format: CustomReminderTexts.text("repeatsEvery", "Repeats every %@"), durationText(reminder.period)))
        }
        if reminder.chimeOnly { parts.append(CustomReminderTexts.text("chimeShort", "chime")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func lastText(_ reminder: CustomReminder, now: Date) -> String? {
        guard reminder.firedTimes > 0, let last = reminder.lastFired else { return nil }
        return String(format: CustomReminderTexts.text("lastFired", "Last %@ (%d times)"), timeText(last, now: now), reminder.firedTimes)
    }
}

// MARK: - List

struct CustomRemindersView: View {
    private let store = CustomReminderStore.shared
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    @State private var reminders: [CustomReminder] = []
    @State private var settings = CustomReminderSettings()
    @State private var now = Date()
    @State private var overdueToAnswer: CustomReminder?

    var body: some View {
        List {
            Section {
                Picker(CustomReminderTexts.text("pause", "Pause all reminders"), selection: pauseChoice) {
                    Text(Texts_Common.off).tag(0)
                    Text(CustomReminderTexts.text("pause.morning", "Until the next morning")).tag(1)
                    Text(CustomReminderTexts.text("pause.manual", "Until I switch them on")).tag(2)
                }
                Toggle(CustomReminderTexts.text("quietNight", "Quiet from midnight to 9 am"), isOn: Binding(
                    get: { settings.quietAtNight },
                    set: { value in
                        var changed = store.settings
                        changed.quietAtNight = value
                        save(changed)
                    }
                ))
            } footer: {
                Text(pauseFooter)
            }

            Section {
                if reminders.isEmpty {
                    Text(CustomReminderTexts.text("none", "No reminders yet."))
                        .foregroundStyle(.secondary)
                }
                ForEach(reminders) { reminder in
                    NavigationLink {
                        CustomReminderEditor(reminderID: reminder.id)
                    } label: {
                        CustomReminderRow(reminder: reminder, now: now)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            done(reminder)
                        } label: {
                            Label(CustomReminderTexts.text("action.done", "Done"), systemImage: "checkmark")
                        }
                        .tint(.green)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(reminder)
                        } label: {
                            Label(Texts_Common.delete, systemImage: "trash")
                        }
                        Button {
                            snooze(reminder, for: reminder.snoozeInterval)
                        } label: {
                            Label(CustomReminderTexts.text("action.snooze", "Snooze"), systemImage: "zzz")
                        }
                        .tint(.orange)
                    }
                    .contextMenu {
                        Button(CustomReminderTexts.text("action.done", "Done")) { done(reminder) }
                        ForEach(CustomReminderDefaults.snoozeChoices, id: \.self) { interval in
                            Button(String(format: CustomReminderTexts.text("snoozeFor", "Snooze for %@"), CustomReminderFormat.durationText(interval))) {
                                snooze(reminder, for: interval)
                            }
                        }
                    }
                }
            } footer: {
                if !reminders.isEmpty {
                    Text(CustomReminderTexts.text("swipeHint", "Swipe right for Done, left to snooze or delete. Touch and hold for more snooze times."))
                }
            }

            Section {
                NavigationLink {
                    CustomReminderEditor(reminderID: nil)
                } label: {
                    Label(CustomReminderTexts.text("add", "Add a reminder"), systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle(CustomReminderTexts.text("title", "Reminders"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .onReceive(clock) { _ in now = Date() }
        .confirmationDialog(CustomReminderTexts.text("reschedule.title", "Reschedule with new timing"),
                            isPresented: Binding(get: { overdueToAnswer != nil }, set: { if !$0 { overdueToAnswer = nil } }),
                            titleVisibility: .visible) {
            if let reminder = overdueToAnswer {
                Button(String(format: CustomReminderTexts.text("reschedule.old", "Keep the old schedule (next %@)"),
                              CustomReminderFormat.timeText(reminder.nextScheduledDate(after: now, calendar: .current), now: now))) {
                    finish(reminder, startingFromNow: false)
                }
                Button(String(format: CustomReminderTexts.text("reschedule.new", "Start again from now (next %@)"),
                              CustomReminderFormat.timeText(reminder.dateOneStepFromNow(now, calendar: .current), now: now))) {
                    finish(reminder, startingFromNow: true)
                }
            }
        } message: {
            Text(CustomReminderTexts.text("reschedule.message", "This reminder was due more than a day ago."))
        }
    }

    // MARK: pause

    private var pauseChoice: Binding<Int> {
        Binding(
            get: {
                if !settings.isPaused(at: now) { return 0 }
                return settings.pausesWithoutEnd ? 2 : 1
            },
            set: { choice in
                var changed = store.settings
                switch choice {
                case 1: changed.pausedUntil = CustomReminderSettings.nextMorning(after: Date(), calendar: .current)
                case 2: changed.pausedUntil = Date.distantFuture
                default: changed.pausedUntil = nil
                }
                save(changed)
            }
        )
    }

    private var pauseFooter: String {
        if settings.isPaused(at: now) {
            if let until = settings.pausedUntil, until != Date.distantFuture {
                return String(format: CustomReminderTexts.text("pausedFooter", "No reminder alerts before %@; one that fell due meanwhile alerts then."),
                              CustomReminderFormat.timeText(until, now: now))
            }
            return CustomReminderTexts.text("pausedForever", "Reminders are paused. Nothing alerts until you switch them on again.")
        }
        return CustomReminderTexts.text("quietFooter", "Quiet nights hold alerts that fall between midnight and 9 am until 9 am.")
    }

    // MARK: actions

    private func reload() {
        now = Date()
        CustomReminderScheduler.refresh(now: now)
        reminders = store.sorted()
        settings = store.settings
    }

    private func save(_ changed: CustomReminderSettings) {
        store.settings = changed
        reload()
    }

    private func done(_ reminder: CustomReminder) {
        if reminder.repeating && reminder.isOverdue(at: Date()) {
            overdueToAnswer = reminder
        } else {
            finish(reminder, startingFromNow: nil)
        }
    }

    private func finish(_ reminder: CustomReminder, startingFromNow: Bool?) {
        store.acknowledge(id: reminder.id, now: Date(), startingFromNow: startingFromNow)
        CustomReminderScheduler.removeDelivered(reminderID: reminder.id)
        reload()
    }

    private func snooze(_ reminder: CustomReminder, for interval: TimeInterval) {
        store.snooze(id: reminder.id, now: Date(), interval: interval)
        CustomReminderScheduler.removeDelivered(reminderID: reminder.id)
        reload()
    }

    private func delete(_ reminder: CustomReminder) {
        store.remove(id: reminder.id)
        CustomReminderScheduler.removeDelivered(reminderID: reminder.id)
        reload()
    }
}

private struct CustomReminderRow: View {
    let reminder: CustomReminder
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reminder.currentTitle)
            Text(CustomReminderFormat.dueText(reminder, now: now))
                .font(.footnote)
                .foregroundStyle(isWaiting ? Color.orange : Color.secondary)
            if let repeats = CustomReminderFormat.repeatText(reminder) {
                Text(repeats)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let last = CustomReminderFormat.lastText(reminder, now: now) {
                Text(last)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(reminder.enabled ? 1 : 0.5)
    }

    /// Due and not snoozed: it waits for an answer.
    private var isWaiting: Bool {
        reminder.isDue(at: now) && !reminder.isSnoozed(at: now)
    }
}

// MARK: - Editor

/// One reminder: xDrip+'s add / edit dialog (title, alternate title, period, repeating, just a chime, weekdays,
/// weekends, speak, graph icon) and its "ask when" time picker (next due).
struct CustomReminderEditor: View {
    @Environment(\.dismiss) private var dismiss

    private let original: CustomReminder?
    @State private var draft: CustomReminder
    @State private var periodValue: Int
    @State private var periodUnit: CustomReminderUnit
    @State private var dueWasPicked: Bool
    @State private var confirmDelete = false

    init(reminderID: String?) {
        let existing = reminderID.flatMap { id in CustomReminderStore.shared.reminder(id: id) }
        original = existing
        let start = existing ?? CustomReminder.make(title: "", period: 86_400, now: Date())
        _draft = State(initialValue: start)
        let split = CustomReminderUnit.split(start.period)
        _periodValue = State(initialValue: split.value)
        _periodUnit = State(initialValue: split.unit)
        _dueWasPicked = State(initialValue: existing != nil)
    }

    private var isNew: Bool { original == nil }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var periodSeconds: TimeInterval {
        CustomReminderUnit.seconds(value: periodValue, unit: periodUnit)
    }

    var body: some View {
        Form {
            Section {
                TextField(CustomReminderTexts.text("editor.title", "Title"), text: $draft.title)
                Toggle(CustomReminderTexts.text("editor.alternating", "Alternate between two titles"), isOn: $draft.alternating)
                if draft.alternating {
                    TextField(CustomReminderTexts.text("editor.alternateTitle", "Other title"), text: $draft.alternateTitle)
                }
            } header: {
                Text(CustomReminderTexts.text("editor.reminderHeader", "Reminder"))
            } footer: {
                if draft.alternating {
                    Text(CustomReminderTexts.text("editor.alternatingFooter", "The two titles take turns each time the reminder comes back, for example \"Left arm\" and \"Right arm\"."))
                }
            }

            Section {
                Toggle(CustomReminderTexts.text("editor.repeating", "Repeats"), isOn: $draft.repeating)
                Stepper(value: Binding(get: { periodValue }, set: { periodValue = $0; periodChanged() }), in: 1...999) {
                    LabeledContent(draft.repeating ? CustomReminderTexts.text("editor.every", "Every") : CustomReminderTexts.text("editor.in", "In"),
                                   value: CustomReminderFormat.durationText(periodSeconds))
                }
                Picker(CustomReminderTexts.text("editor.unit", "Unit"), selection: Binding(get: { periodUnit }, set: { periodUnit = $0; periodChanged() })) {
                    ForEach(CustomReminderUnit.allCases, id: \.self) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                DatePicker(CustomReminderTexts.text("editor.nextDue", "Next due"),
                           selection: Binding(get: { draft.nextDue }, set: { draft.nextDue = $0; dueWasPicked = true }),
                           displayedComponents: [.date, .hourAndMinute])
                Toggle(CustomReminderTexts.text("editor.weekdays", "Weekdays"), isOn: $draft.weekdays)
                Toggle(CustomReminderTexts.text("editor.weekends", "Weekends"), isOn: $draft.weekends)
            } header: {
                Text(CustomReminderTexts.text("editor.scheduleHeader", "Schedule"))
            } footer: {
                Text(CustomReminderTexts.text("editor.scheduleFooter", "When it comes back, a day that is switched off is skipped. A new reminder is first due one period from now unless you pick the time."))
            }

            Section {
                Toggle(CustomReminderTexts.text("editor.chime", "Just a chime"), isOn: $draft.chimeOnly)
                Toggle(CustomReminderTexts.text("editor.silent", "No sound"), isOn: $draft.silent)
                Toggle(CustomReminderTexts.text("editor.speak", "Read it aloud"), isOn: $draft.speak)
                Toggle(CustomReminderTexts.text("editor.chart", "Mark it on the chart"), isOn: $draft.markOnChart)
                Toggle(CustomReminderTexts.text("editor.enabled", "On"), isOn: $draft.enabled)
            } header: {
                Text(CustomReminderTexts.text("editor.alertHeader", "Alert"))
            } footer: {
                Text(CustomReminderTexts.text("editor.alertFooter", "A chime comes once and needs no answer: a repeating one simply moves on to its next time. Reading aloud works while the app is open. Marking adds a note \"Reminder: title\" to your treatments when the reminder falls due; the app adds it the next time it opens."))
            }

            if !isNew {
                Section {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Text(Texts_Common.delete)
                    }
                }
            }
        }
        .navigationTitle(isNew ? CustomReminderTexts.text("editor.newTitle", "New reminder") : CustomReminderTexts.text("editor.editTitle", "Edit reminder"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(Texts_Common.save) { save() }
                    .disabled(!canSave)
            }
        }
        .alert(CustomReminderTexts.text("editor.deleteTitle", "Delete this reminder?"), isPresented: $confirmDelete) {
            Button(Texts_Common.delete, role: .destructive) { delete() }
            Button(Texts_Common.Cancel, role: .cancel) {}
        }
    }

    /// A new reminder that was not given a time of its own follows its period (xDrip+ `Reminder.create`).
    private func periodChanged() {
        draft.period = periodSeconds
        if isNew && !dueWasPicked {
            draft.nextDue = Date().addingTimeInterval(periodSeconds)
        }
    }

    private func save() {
        var saved = draft
        saved.title = saved.title.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.alternateTitle = saved.alternateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.period = periodSeconds
        if !saved.weekdays && !saved.weekends {
            saved.weekdays = true
            saved.weekends = true
        }
        if !saved.alternating { saved.alternate = false }
        // xDrip+ clears a snooze when the due time is changed by hand. The new time is one of the current time zone.
        if let original, original.nextDue != saved.nextDue {
            saved.snoozedUntil = nil
            saved.timeZone = nil
        }
        CustomReminderStore.shared.upsert(saved)
        CustomReminderScheduler.refresh()
        dismiss()
    }

    private func delete() {
        CustomReminderStore.shared.remove(id: draft.id)
        CustomReminderScheduler.removeDelivered(reminderID: draft.id)
        CustomReminderScheduler.refresh()
        dismiss()
    }
}
