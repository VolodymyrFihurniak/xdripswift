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
        CustomReminderTexts.text("footer", "A reminder is a notification, so it comes when the app is closed. When it needs an answer it comes again 10, 30, 60, 100 and 150 minutes later until you tap Done or Snooze on it. Reminders with one signal do not wait for an answer.")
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

    /// "every 3 weeks", "every day".
    static func everyText(_ period: TimeInterval) -> String {
        let split = CustomReminderUnit.split(period)
        guard split.value > 1 else {
            switch split.unit {
            case .minutes: return CustomReminderTexts.text("screen.everyMinute", "every minute")
            case .hours: return CustomReminderTexts.text("screen.everyHour", "every hour")
            case .days: return CustomReminderTexts.text("screen.everyDay", "every day")
            case .weeks: return CustomReminderTexts.text("screen.everyWeek", "every week")
            }
        }
        return String(format: CustomReminderTexts.text("screen.everyFormat", "every %@"), durationText(period))
    }

    /// "5 days", the largest unit only.
    static func timeLeft(until date: Date, now: Date) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 1
        return formatter.string(from: max(60, date.timeIntervalSince(now))) ?? ""
    }

    /// The time today, the day by name within a week, otherwise the date.
    static func dayText(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        let isNear = date.timeIntervalSince(now) < 7 * 86_400
        return isNear ? date.formatted(.dateTime.weekday(.wide).day().month(.wide)) : date.formatted(.dateTime.day().month(.wide))
    }

    /// The second line of a reminder in the list: when it comes, or until when it waits, and how often.
    static func detailText(_ reminder: CustomReminder, now: Date) -> String {
        if !reminder.enabled {
            return lastText(reminder, now: now) ?? CustomReminderTexts.text("completed", "Completed")
        }
        var parts: [String] = []
        if let snoozed = reminder.snoozedUntil, snoozed > now {
            let format = reminder.nextDue <= now
                ? CustomReminderTexts.text("snoozedUntil", "Snoozed until %@")
                : CustomReminderTexts.text("postponedUntil", "Postponed until %@")
            parts.append(String(format: format, timeText(snoozed, now: now)))
        } else if reminder.nextDue <= now {
            parts.append(String(format: CustomReminderTexts.text("screen.wasDueFormat", "was due %@"), timeText(reminder.nextDue, now: now)))
        } else {
            parts.append(dayText(reminder.nextDue, now: now))
        }
        if reminder.repeating { parts.append(everyText(reminder.period)) }
        if let other = nextTitle(reminder) {
            parts.append(String(format: CustomReminderTexts.text("screen.thenFormat", "then “%@”"), other))
        }
        return parts.joined(separator: ", ")
    }

    /// The title the reminder has the time after, when two of them take turns.
    static func nextTitle(_ reminder: CustomReminder) -> String? {
        guard reminder.repeating, reminder.alternating else { return nil }
        var following = reminder
        following.alternate.toggle()
        return following.currentTitle == reminder.currentTitle ? nil : following.currentTitle
    }

    static func lastText(_ reminder: CustomReminder, now: Date) -> String? {
        guard reminder.firedTimes > 0, let last = reminder.lastFired else { return nil }
        return String(format: CustomReminderTexts.text("lastFired", "Last %@ (%d times)"), timeText(last, now: now), reminder.firedTimes)
    }

    /// A picture that fits the words of the title, a bell when none does.
    static func symbol(for title: String) -> String {
        let words = title.lowercased()
        func has(_ parts: [String]) -> Bool { parts.contains { words.contains($0) } }
        if has(["order", "buy", "замов", "купи"]) { return "cart.fill" }
        if has(["needle", "голк"]) { return "syringe.fill" }
        if has(["cartridge", "reservoir", "картридж", "резервуар"]) { return "cylinder.fill" }
        if has(["sensor", "сенсор", "датчик"]) { return "sensor.tag.radiowaves.forward.fill" }
        return "bell.fill"
    }
}

// MARK: - List

/// What the editor sheet shows: an existing reminder, or a new one with a title filled in.
private struct CustomReminderEditorTarget: Identifiable {
    let id = UUID()
    var reminderID: String?
    var title = ""
}

struct CustomRemindersView: View {
    private let store = CustomReminderStore.shared
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    @State private var reminders: [CustomReminder] = []
    @State private var settings = CustomReminderSettings()
    @State private var now = Date()
    @State private var overdueToAnswer: CustomReminder?
    @State private var editing: CustomReminderEditorTarget?

    /// Due and not snoozed: they wait for an answer.
    private var waiting: [CustomReminder] {
        reminders.filter { $0.isDue(at: now) && !$0.isSnoozed(at: now) }
    }

    private var coming: [CustomReminder] {
        reminders.filter { $0.enabled && !($0.isDue(at: now) && !$0.isSnoozed(at: now)) }
            .sorted { $0.alertDate < $1.alertDate }
    }

    private var finished: [CustomReminder] { reminders.filter { !$0.enabled } }

    var body: some View {
        List {
            if settings.isPaused(at: now) { pausedSection }
            if !waiting.isEmpty { waitingSection }
            comingSection
            quickSection
            if !finished.isEmpty {
                Section(header: Text(CustomReminderTexts.text("screen.off", "Completed or off"))) {
                    ForEach(finished) { reminder in row(reminder) }
                }
            }
            MorningSummaryPreviewSection()
            quietSection
        }
        .navigationTitle(CustomReminderTexts.text("title", "Reminders"))
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { editing = CustomReminderEditorTarget() } label: { Image(systemName: "plus") }
                    .accessibilityLabel(CustomReminderTexts.text("add", "Add a reminder"))
                Menu {
                    Picker(CustomReminderTexts.text("pause", "Pause all reminders"), selection: pauseChoice) {
                        Text(CustomReminderTexts.text("screen.notPaused", "Not paused")).tag(0)
                        Text(CustomReminderTexts.text("pause.morning", "Until the next morning")).tag(1)
                        Text(CustomReminderTexts.text("pause.manual", "Until I switch them on")).tag(2)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(CustomReminderTexts.text("pause", "Pause all reminders"))
            }
        }
        .sheet(item: $editing, onDismiss: { reload() }) { target in
            CustomReminderEditor(reminderID: target.reminderID, title: target.title)
        }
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

    // MARK: sections

    private var pausedSection: some View {
        Section {
            HStack(spacing: 12) {
                Label(pausedText, systemImage: "pause.circle.fill")
                    .foregroundStyle(ConstantsAppColors.caution)
                Spacer(minLength: 8)
                Button(CustomReminderTexts.text("screen.resume", "Switch on")) { pauseChoice.wrappedValue = 0 }
                    .buttonStyle(.borderless)
            }
        }
    }

    private var waitingSection: some View {
        Section(header: Text(CustomReminderTexts.text("screen.now", "Now")).foregroundStyle(ConstantsAppColors.warning)) {
            ForEach(waiting) { reminder in
                answering(reminder) {
                    CustomReminderWaitingCard(
                        reminder: reminder, now: now,
                        open: { editing = CustomReminderEditorTarget(reminderID: reminder.id) },
                        done: { done(reminder) },
                        snooze: { interval in snooze(reminder, for: interval) })
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
    }

    private var comingSection: some View {
        Section {
            if coming.isEmpty {
                Text(reminders.isEmpty ? CustomReminderTexts.text("none", "No reminders yet.") : CustomReminderTexts.text("screen.nothingAhead", "Nothing else ahead."))
                    .foregroundStyle(.secondary)
            }
            ForEach(coming) { reminder in row(reminder) }
        } header: {
            Text(CustomReminderTexts.text("screen.next", "Next"))
        } footer: {
            if !reminders.isEmpty {
                Text(CustomReminderTexts.text("swipeHint", "Swipe right for Done, left to snooze or delete. Touch and hold for more snooze times."))
            }
        }
    }

    private var quickSection: some View {
        Section(header: Text(CustomReminderTexts.text("screen.quick", "Add quickly"))) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickButton(CustomReminderTexts.text("screen.needle", "Needle"), title: CustomReminderTexts.text("screen.needleTitle", "Change the needle"))
                    quickButton(CustomReminderTexts.text("screen.cartridge", "Cartridge"), title: CustomReminderTexts.text("screen.cartridgeTitle", "Change the cartridge"))
                    quickButton(CustomReminderTexts.text("screen.sensor", "Sensor"), title: CustomReminderTexts.text("screen.sensorTitle", "Change the sensor"))
                    quickButton(CustomReminderTexts.text("screen.own", "Your own"), title: "", symbol: "pencil")
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    /// Opens the editor with the title filled in; nothing is saved until "Save".
    private func quickButton(_ name: String, title: String, symbol: String = "plus") -> some View {
        Button { editing = CustomReminderEditorTarget(title: title) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(ConstantsAppColors.accent)
                Text(name).foregroundStyle(ConstantsAppColors.primaryText)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(ConstantsAppColors.card, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
    }

    private var quietSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { settings.quietAtNight },
                set: { value in
                    var changed = store.settings
                    changed.quietAtNight = value
                    save(changed)
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CustomReminderTexts.text("quietNight", "Quiet from midnight to 9 am"))
                    Text(CustomReminderTexts.text("screen.quietDetail", "It comes at 9, nothing is lost"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ reminder: CustomReminder) -> some View {
        answering(reminder) {
            Button { editing = CustomReminderEditorTarget(reminderID: reminder.id) } label: {
                CustomReminderRow(reminder: reminder, now: now)
            }
            .buttonStyle(.plain)
        }
    }

    /// The swipes and the menu that answer a reminder, the same on a card and on a row.
    private func answering<Content: View>(_ reminder: CustomReminder, @ViewBuilder content: () -> Content) -> some View {
        content()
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
                CustomReminderSnoozeChoices { interval in snooze(reminder, for: interval) }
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

    private var pausedText: String {
        if let until = settings.pausedUntil, until != Date.distantFuture {
            return String(format: CustomReminderTexts.text("pausedFooter", "No reminder alerts before %@; one that fell due meanwhile alerts then."),
                          CustomReminderFormat.timeText(until, now: now))
        }
        return CustomReminderTexts.text("pausedForever", "Reminders are paused. Nothing alerts until you switch them on again.")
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

private struct CustomReminderSnoozeChoices: View {
    let snooze: (TimeInterval) -> Void

    var body: some View {
        ForEach(CustomReminderDefaults.snoozeChoices, id: \.self) { interval in
            Button(String(format: CustomReminderTexts.text("snoozeFor", "Snooze for %@"), CustomReminderFormat.durationText(interval))) {
                snooze(interval)
            }
        }
    }
}

private struct CustomReminderIcon: View {
    let title: String

    var body: some View {
        Image(systemName: CustomReminderFormat.symbol(for: title))
            .font(.subheadline)
            .foregroundStyle(ConstantsAppColors.accent)
            .frame(width: 36, height: 36)
            .background(ConstantsAppColors.accent.opacity(0.18), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A reminder that is due now, with its two answers.
private struct CustomReminderWaitingCard: View {
    let reminder: CustomReminder
    let now: Date
    let open: () -> Void
    let done: () -> Void
    let snooze: (TimeInterval) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: open) {
                HStack(spacing: 12) {
                    CustomReminderIcon(title: reminder.currentTitle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reminder.currentTitle)
                            .font(.headline)
                            .foregroundStyle(ConstantsAppColors.primaryText)
                        Text(CustomReminderFormat.detailText(reminder, now: now))
                            .font(.footnote)
                            .foregroundStyle(ConstantsAppColors.warning)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            HStack(spacing: 10) {
                Button(action: done) {
                    Label(CustomReminderTexts.text("action.done", "Done"), systemImage: "checkmark")
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(ConstantsAppColors.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                Menu {
                    CustomReminderSnoozeChoices(snooze: snooze)
                } label: {
                    Text(CustomReminderTexts.text("action.snooze", "Snooze"))
                        .font(.headline)
                        .foregroundStyle(ConstantsAppColors.primaryText)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(ConstantsAppColors.secondCard, in: Capsule())
                        .contentShape(Capsule())
                } primaryAction: {
                    snooze(reminder.snoozeInterval)
                }
            }
        }
        .padding(16)
        .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(ConstantsAppColors.warning, lineWidth: 1.5))
    }
}

private struct CustomReminderRow: View {
    let reminder: CustomReminder
    let now: Date

    var body: some View {
        HStack(spacing: 12) {
            CustomReminderIcon(title: reminder.currentTitle)
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.currentTitle)
                Text(CustomReminderFormat.detailText(reminder, now: now))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if reminder.enabled {
                Text(CustomReminderFormat.timeLeft(until: reminder.alertDate, now: now))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ConstantsAppColors.tertiaryText)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .opacity(reminder.enabled ? 1 : 0.5)
    }
}

/// The morning summary with a sample: the text of the last night, or an example while there is none.
private struct MorningSummaryPreviewSection: View {
    /// Watched so that a change on the next screen shows at once.
    @AppStorage(MorningSummarySettings.key) private var stored: Data?
    @State private var lastNight: String?

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "moon.fill")
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.accent)
                    .frame(width: 36, height: 36)
                    .background(ConstantsAppColors.accent.opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(CustomReminderTexts.text("summary.title", "Summary of the night")).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        Text(MorningSummarySettings.timeOfDay(settings.sendMinutes).formatted(date: .omitted, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(lastNight ?? example)
                        .font(.footnote)
                    Text(lastNight == nil ? CustomReminderTexts.text("screen.example", "an example") : CustomReminderTexts.text("screen.lastNight", "your last night"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(ConstantsAppColors.secondCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(settings.enabled ? 1 : 0.5)
            .accessibilityElement(children: .combine)
            .listRowSeparator(.hidden)
            .task(id: stored) { @MainActor in lastNight = MorningSummaryScheduler.shared.lastNightText() }
            NavigationLink {
                MorningSummaryView()
            } label: {
                HStack {
                    Text(settings.enabled ? CustomReminderTexts.text("screen.summaryQuiet", "It comes without a sound") : CustomReminderTexts.text("screen.summaryOff", "Not sent now"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(CustomReminderTexts.text("screen.change", "Change"))
                        .foregroundStyle(ConstantsAppColors.accent)
                }
            }
        } header: {
            Text(CustomReminderTexts.text("summary.row", "Morning summary of the night"))
        }
    }

    private var settings: MorningSummarySettings {
        stored == nil ? MorningSummarySettings() : MorningSummarySettings.load()
    }

    private var example: String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let average = (122.0).mgDlToMmolAndToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
        return String(format: CustomReminderTexts.text("summary.range", "In range %d%% · average %@"), 92, average)
    }
}

// MARK: - Editor

/// One reminder: xDrip+'s add / edit dialog (title, alternate title, period, repeating, just a chime, weekdays,
/// weekends, speak, graph icon) and its "ask when" time picker (next due). Shown as a sheet.
struct CustomReminderEditor: View {
    @Environment(\.dismiss) private var dismiss

    private let original: CustomReminder?
    @State private var draft: CustomReminder
    @State private var frequency: CustomReminderFrequency
    @State private var periodValue: Int
    @State private var periodUnit: CustomReminderUnit
    @State private var dueWasPicked: Bool
    @State private var confirmDelete = false

    /// - Parameter title: fills the field of a new reminder.
    init(reminderID: String?, title: String = "") {
        let existing = reminderID.flatMap { id in CustomReminderStore.shared.reminder(id: id) }
        original = existing
        let start = existing ?? CustomReminder.make(title: title, period: 86_400, now: Date())
        _draft = State(initialValue: start)
        _frequency = State(initialValue: CustomReminderFrequency(repeating: start.repeating, period: start.period))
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
        NavigationStack {
            Form {
                titleSection
                frequencySection
                scheduleSection
                alertSection
                optionsSection
                if !isNew { existingSection }
            }
            .navigationTitle(isNew ? CustomReminderTexts.text("editor.newTitle", "New reminder") : CustomReminderTexts.text("editor.editTitle", "Edit reminder"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Texts_Common.Cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.save) { save() }
                        .disabled(!canSave)
                }
            }
            .alert(CustomReminderTexts.text("editor.deleteTitle", "Delete this reminder?"), isPresented: $confirmDelete) {
                Button(Texts_Common.delete, role: .destructive) { delete() }
                Button(Texts_Common.Cancel, role: .cancel) {}
            }
        }
    }

    private var titleSection: some View {
        Section {
            HStack {
                TextField(CustomReminderTexts.text("editor.title", "Title"), text: $draft.title)
                if !draft.title.isEmpty {
                    Button { draft.title = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(ConstantsAppColors.tertiaryText)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(CustomReminderTexts.text("screen.clear", "Clear the title"))
                }
            }
            if draft.alternating {
                TextField(CustomReminderTexts.text("editor.alternateTitle", "Other title"), text: $draft.alternateTitle)
                Toggle(CustomReminderTexts.text("editor.alternating", "Alternate between two titles"), isOn: $draft.alternating)
            }
        } footer: {
            if draft.alternating {
                Text(CustomReminderTexts.text("editor.alternatingFooter", "The two titles take turns each time the reminder comes back, for example \"Left arm\" and \"Right arm\"."))
            } else {
                Button(CustomReminderTexts.text("screen.alternate", "Alternate two titles, like “left” and “right arm”")) { draft.alternating = true }
                    .font(.footnote)
            }
        }
    }

    private var frequencySection: some View {
        Section(header: Text(CustomReminderTexts.text("screen.howOften", "How often"))) {
            Picker(CustomReminderTexts.text("screen.howOften", "How often"), selection: Binding(get: { frequency }, set: { choose($0) })) {
                Text(CustomReminderTexts.text("screen.once", "once")).tag(CustomReminderFrequency.once)
                Text(CustomReminderTexts.text("screen.daily", "daily")).tag(CustomReminderFrequency.daily)
                Text(CustomReminderTexts.text("screen.threeDays", "3 days")).tag(CustomReminderFrequency.everyThreeDays)
                Text(CustomReminderTexts.text("screen.weekly", "week")).tag(CustomReminderFrequency.weekly)
                Text(CustomReminderTexts.text("screen.ownPeriod", "own")).tag(CustomReminderFrequency.own)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if frequency == .own {
                Stepper(value: Binding(get: { periodValue }, set: { periodValue = $0; periodChanged() }), in: 1...999) {
                    LabeledContent(CustomReminderTexts.text("editor.every", "Every"), value: CustomReminderFormat.durationText(periodSeconds))
                }
                Picker(CustomReminderTexts.text("editor.unit", "Unit"), selection: Binding(get: { periodUnit }, set: { periodUnit = $0; periodChanged() })) {
                    ForEach(CustomReminderUnit.allCases, id: \.self) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
            }
        }
    }

    private var scheduleSection: some View {
        Section {
            DatePicker(dueLabel, selection: Binding(get: { draft.nextDue }, set: { draft.nextDue = $0; dueWasPicked = true }),
                       displayedComponents: [.date, .hourAndMinute])
            if frequency != .once {
                Text(upcomingText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker(CustomReminderTexts.text("screen.days", "On which days"),
                       selection: Binding(get: { CustomReminderDays(draft) }, set: { $0.apply(to: &draft) })) {
                    Text(CustomReminderTexts.text("screen.daysEvery", "any day")).tag(CustomReminderDays.every)
                    Text(CustomReminderTexts.text("screen.daysWeekdays", "not on weekends")).tag(CustomReminderDays.weekdays)
                    Text(CustomReminderTexts.text("screen.daysWeekends", "only on weekends")).tag(CustomReminderDays.weekends)
                }
            }
        }
    }

    private var dueLabel: String {
        if !isNew { return CustomReminderTexts.text("editor.nextDue", "Next due") }
        return frequency == .once ? CustomReminderTexts.text("screen.when", "When") : CustomReminderTexts.text("screen.first", "First")
    }

    /// "Then 6 Jan, 9 Jan, 12 Jan…": what the chosen period and days lead to. Hours and minutes get their time.
    private var upcomingText: String {
        let showsTime = !draft.followsTheClock
        let dates = draft.upcoming(3, calendar: .current).map { date in
            showsTime ? date.formatted(.dateTime.day().month(.abbreviated).hour().minute()) : date.formatted(.dateTime.day().month(.abbreviated))
        }
        return String(format: CustomReminderTexts.text("screen.thenDatesFormat", "Then %@…"), dates.joined(separator: ", "))
    }

    private var alertSection: some View {
        Section(header: Text(CustomReminderTexts.text("screen.howToRemind", "How to remind"))) {
            alertRow(.untilAnswered, symbol: "bell", title: CustomReminderTexts.text("screen.untilAnswered", "Until I answer"),
                     detail: CustomReminderTexts.text("screen.untilAnsweredDetail", "again after 10, 30, 60, 100 and 150 min"))
            alertRow(.single, symbol: "speaker.wave.2", title: CustomReminderTexts.text("screen.single", "One signal"),
                     detail: CustomReminderTexts.text("screen.singleDetail", "no answer needed, it moves on by itself"))
            alertRow(.quiet, symbol: "bell.slash", title: CustomReminderTexts.text("screen.quiet", "Quietly"),
                     detail: CustomReminderTexts.text("screen.quietStyleDetail", "only a notification on the screen"))
            if draft.silent {
                Toggle(CustomReminderTexts.text("screen.quietOnce", "Only once, without an answer"), isOn: $draft.chimeOnly)
            }
        }
    }

    private func alertRow(_ style: CustomReminderAlertStyle, symbol: String, title: String, detail: String) -> some View {
        let isChosen = CustomReminderAlertStyle(draft) == style
        return Button { style.apply(to: &draft) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.accent)
                    .frame(width: 32, height: 32)
                    .background(ConstantsAppColors.accent.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(isChosen ? .semibold : .regular)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: isChosen ? "checkmark" : "circle")
                    .foregroundStyle(isChosen ? ConstantsAppColors.accent : ConstantsAppColors.tertiaryText)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var optionsSection: some View {
        Section {
            optionToggle(CustomReminderTexts.text("editor.speak", "Read it aloud"), detail: CustomReminderTexts.text("screen.speakDetail", "while the app is open"), isOn: $draft.speak)
            optionToggle(CustomReminderTexts.text("editor.chart", "Mark it on the chart"), detail: CustomReminderTexts.text("screen.chartDetail", "a note with the title when it falls due"), isOn: $draft.markOnChart)
            if !isNew {
                Toggle(CustomReminderTexts.text("editor.enabled", "On"), isOn: $draft.enabled)
            }
        } footer: {
            if let original, let last = CustomReminderFormat.lastText(original, now: Date()) {
                Text(last)
            }
        }
    }

    private func optionToggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var existingSection: some View {
        Section {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Text(Texts_Common.delete)
            }
        }
    }

    private func choose(_ choice: CustomReminderFrequency) {
        frequency = choice
        draft.repeating = choice != .once
        guard let period = choice.period else { return }
        let split = CustomReminderUnit.split(period)
        periodValue = split.value
        periodUnit = split.unit
        periodChanged()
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
