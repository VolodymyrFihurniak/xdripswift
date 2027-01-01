//
//  CustomReminders.swift
//  xdrip
//
//  Custom recurring reminders: insulin, site change, a sensor to order, anything the person names.
//  Port of xDrip+ `models/Reminder.java` and `Reminders.java` (NightscoutFoundation/xDrip, GPL-3.0) to iOS
//  local notifications, see docs/custom-reminders.md. Settings > Alerts and notifications > Reminders.
//
//  xDrip+ runs a timer on the phone that raises an alert when a reminder is due, then re-alerts every
//  10 minutes x the number of alerts until the reminder is swiped. iOS has no timer for a suspended app,
//  so everything is decided in advance: `CustomReminderPlanner` (pure) turns the reminders into the
//  notifications that will be delivered, `CustomReminderScheduler` replaces the pending ones with that
//  plan whenever something changes, the app opens or a notification button is pressed.
//

import Foundation
import UserNotifications
import AVFoundation
import os

// MARK: - Texts

enum CustomReminderTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("reminders." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Constants

enum CustomReminderDefaults {
    /// xDrip+ `default_snooze`: used until the person has chosen another snooze time.
    static let defaultSnooze: TimeInterval = 30 * 60
    /// xDrip+ `isOverdue`: past this, marking a reminder done asks whether to keep its schedule.
    static let overdueInterval: TimeInterval = 24 * 3600
    /// xDrip+ alerted again 10 minutes x alerts done since the last alert (10, 20, 30 ... minutes apart) until the
    /// reminder was answered. iOS cannot run code at those times, so this many follow-ups are scheduled together
    /// with the first alert, at 10, 30, 60, 100 and 150 minutes after it.
    static let followUpOffsets: [TimeInterval] = [600, 1800, 3600, 6000, 9000]
    /// A repeating "just a chime" reminder needs no answer: its next few times are scheduled in advance.
    static let chimeOccurrencesAhead = 6
    /// iOS keeps at most 64 pending notifications for the whole app.
    static let maximumPendingNotifications = 40
    /// xDrip+ `isNight`: midnight to 9 am.
    static let nightEndsAtHour = 9
    /// xDrip+ restarts paused reminders at 10 in the morning.
    static let resumeHour = 10
    static let snoozeChoices: [TimeInterval] = [600, 1800, 3600, 10_800, 86_400]
    static let minimumPeriod: TimeInterval = 60
}

// MARK: - Period units

enum CustomReminderUnit: String, CaseIterable, Codable {
    case minutes
    case hours
    case days
    case weeks

    var seconds: TimeInterval {
        switch self {
        case .minutes: return 60
        case .hours: return 3600
        case .days: return 86_400
        case .weeks: return 604_800
        }
    }

    var calendarUnit: NSCalendar.Unit {
        switch self {
        case .minutes: return .minute
        case .hours: return .hour
        case .days: return .day
        case .weeks: return .weekOfMonth
        }
    }

    var title: String {
        switch self {
        case .minutes: return CustomReminderTexts.text("unit.minutes", "Minutes")
        case .hours: return CustomReminderTexts.text("unit.hours", "Hours")
        case .days: return CustomReminderTexts.text("unit.days", "Days")
        case .weeks: return CustomReminderTexts.text("unit.weeks", "Weeks")
        }
    }

    /// The whole number of the largest unit that makes `period` exactly, for the editor (xDrip+ `periodInUnits`).
    static func split(_ period: TimeInterval) -> (value: Int, unit: CustomReminderUnit) {
        let total = max(CustomReminderDefaults.minimumPeriod, period.rounded())
        for unit in [CustomReminderUnit.weeks, CustomReminderUnit.days, CustomReminderUnit.hours] {
            if total.truncatingRemainder(dividingBy: unit.seconds) == 0 {
                return (Int(total / unit.seconds), unit)
            }
        }
        return (max(1, Int((total / 60).rounded())), .minutes)
    }

    static func seconds(value: Int, unit: CustomReminderUnit) -> TimeInterval {
        Double(max(1, value)) * unit.seconds
    }
}

// MARK: - Reminder

/// One reminder, stored as JSON in UserDefaults (`CustomReminderStore`). Fields follow xDrip+ `Reminder`:
/// title, alternate title, next due, period, enabled, repeating, "chime only", weekdays, weekends, speak, graph icon
/// (`markOnChart`), snoozed till, last snoozed for, last fired, fired times. Not ported: home Wi-Fi only (iOS gives an app
/// no network name without location access), a chosen sound file (iOS notification sounds must be in the app), priority.
struct CustomReminder: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var alternateTitle: String
    var alternating: Bool
    /// True while the alternate title is the current one.
    var alternate: Bool
    var nextDue: Date
    var period: TimeInterval
    var enabled: Bool
    var repeating: Bool
    /// xDrip+ `chime_only`: alerts once and moves on (or completes) without waiting for an answer.
    var chimeOnly: Bool
    var weekdays: Bool
    var weekends: Bool
    var speak: Bool
    var silent: Bool
    /// xDrip+ `graphicon`: a Note treatment "Reminder: title" is added when the reminder falls due.
    var markOnChart: Bool
    var snoozedUntil: Date?
    var lastSnoozedFor: TimeInterval
    var lastFired: Date?
    var firedTimes: Int
    /// The time zone whose time of day `nextDue` was set in, nil until the next refresh records it.
    var timeZone: String?

    enum CodingKeys: String, CodingKey {
        case id, title, alternateTitle, alternating, alternate, nextDue, period, enabled, repeating, chimeOnly
        case weekdays, weekends, speak, silent, markOnChart, snoozedUntil, lastSnoozedFor, lastFired, firedTimes, timeZone
    }

    /// xDrip+ `Reminder.create`: enabled, repeating, first due one period from now.
    static func make(title: String, period: TimeInterval, now: Date, id: String = UUID().uuidString) -> CustomReminder {
        let step = max(CustomReminderDefaults.minimumPeriod, period)
        return CustomReminder(id: id, title: title, alternateTitle: "", alternating: false, alternate: false,
                              nextDue: now.addingTimeInterval(step), period: step, enabled: true, repeating: true,
                              chimeOnly: false, weekdays: true, weekends: true, speak: false, silent: false,
                              markOnChart: false, snoozedUntil: nil, lastSnoozedFor: 0, lastFired: nil, firedTimes: 0)
    }

    // MARK: state

    /// xDrip+ `getTitle`: the alternate title only while alternating and one is typed.
    var currentTitle: String {
        let other = alternateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return alternating && alternate && !other.isEmpty ? other : title
    }

    var step: TimeInterval { max(CustomReminderDefaults.minimumPeriod, period) }

    func isDue(at now: Date) -> Bool { enabled && nextDue <= now }

    func isSnoozed(at now: Date) -> Bool { (snoozedUntil ?? .distantPast) > now }

    func isOverdue(at now: Date) -> Bool {
        isDue(at: now) && nextDue <= now.addingTimeInterval(-CustomReminderDefaults.overdueInterval)
    }

    /// When the reminder next alerts: its due time, or the end of a snooze when that is later.
    var alertDate: Date { max(nextDue, snoozedUntil ?? nextDue) }

    /// xDrip+ `last_snoozed_for > 0 ? last_snoozed_for : default_snooze`.
    var snoozeInterval: TimeInterval { lastSnoozedFor > 0 ? lastSnoozedFor : CustomReminderDefaults.defaultSnooze }

    /// Weekdays and weekends both off count as both on (xDrip+ turns both on when neither is set).
    func allowsDay(of date: Date, calendar: Calendar) -> Bool {
        guard weekdays != weekends else { return true }
        let weekday = calendar.component(.weekday, from: date)
        let isWeekend = weekday == 1 || weekday == 7
        return isWeekend ? weekends : weekdays
    }

    /// Moves a date to the next allowed day, keeping the time of day.
    private func movedToAllowedDay(_ date: Date, calendar: Calendar) -> Date {
        var result = date
        var moves = 0
        while !allowsDay(of: result, calendar: calendar) && moves < 7 {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result.addingTimeInterval(86_400)
            moves += 1
        }
        return result
    }

    // MARK: time of day

    /// A period of whole days keeps its time of day when the clocks or the time zone change, like an alarm clock.
    /// A shorter period is an interval.
    var followsTheClock: Bool { step.truncatingRemainder(dividingBy: 86_400) == 0 }

    /// `nextDue` as the same day and time of day in the calendar's zone.
    private func wallClockDue(in calendar: Calendar) -> Date {
        guard followsTheClock, let timeZone, timeZone != calendar.timeZone.identifier,
              let zone = TimeZone(identifier: timeZone) else { return nextDue }
        var origin = calendar
        origin.timeZone = zone
        let parts = origin.dateComponents([.year, .month, .day, .hour, .minute, .second], from: nextDue)
        return calendar.date(from: parts) ?? nextDue
    }

    /// `count` periods after `date`: calendar days for a period of whole days.
    private func stepped(_ date: Date, by count: Int, calendar: Calendar) -> Date {
        let interval = date.addingTimeInterval(Double(count) * step)
        guard followsTheClock else { return interval }
        return calendar.date(byAdding: .day, value: count * Int(step / 86_400), to: date) ?? interval
    }

    /// Moves the due time to the same time of day in the calendar's zone. One that is already due, or whose new
    /// time has passed, keeps its moment; the following ones use the new zone either way.
    mutating func follow(_ calendar: Calendar, now: Date) {
        let zone = calendar.timeZone.identifier
        guard let old = timeZone, followsTheClock else {
            timeZone = zone
            return
        }
        guard old != zone else { return }
        let moved = wallClockDue(in: calendar)
        guard nextDue > now, moved > now else { return }
        // a postponement is counted from the due time
        if let until = snoozedUntil, until > nextDue { snoozedUntil = until.addingTimeInterval(moved.timeIntervalSince(nextDue)) }
        nextDue = moved
        timeZone = zone
    }

    /// xDrip+ `getPotentialNextSchedule`: the first due time + n x period (n >= 1) that is not in the past.
    func nextScheduledDate(after now: Date, calendar: Calendar) -> Date {
        let start = wallClockDue(in: calendar)
        var periods = max(1, Int((now.timeIntervalSince(start) / step).rounded(.down)))
        while stepped(start, by: periods, calendar: calendar) < now { periods += 1 }
        return movedToAllowedDay(stepped(start, by: periods, calendar: calendar), calendar: calendar)
    }

    /// The due time that follows `date` in the series.
    func scheduledDate(following date: Date, calendar: Calendar) -> Date {
        let base = date == nextDue ? wallClockDue(in: calendar) : date
        return movedToAllowedDay(stepped(base, by: 1, calendar: calendar), calendar: calendar)
    }

    /// One period from `now` ("new timing" of xDrip+'s reschedule question).
    func dateOneStepFromNow(_ now: Date, calendar: Calendar) -> Date {
        movedToAllowedDay(stepped(now, by: 1, calendar: calendar), calendar: calendar)
    }

    // MARK: changes

    /// xDrip+ `schedule_next(when)`: flips the alternate title, forgets a snooze.
    mutating func scheduleNext(at date: Date) {
        nextDue = date
        if alternating { alternate.toggle() }
        snoozedUntil = nil
        timeZone = nil
    }

    /// xDrip+ `snoozeReminder`: a due reminder is snoozed from now, one not yet due is postponed from its due time.
    mutating func snooze(for interval: TimeInterval, at now: Date) {
        let length = max(CustomReminderDefaults.minimumPeriod, interval)
        lastSnoozedFor = length
        snoozedUntil = isDue(at: now) ? now.addingTimeInterval(length) : nextDue.addingTimeInterval(length)
    }

    /// xDrip+ `rescheduleOrCancelReminder`: a repeating (or not yet due) reminder moves to its next time, a one-off that
    /// is due is completed. `startingFromNow` is the "new timing" answer for a reminder that is a day or more overdue.
    mutating func acknowledge(at now: Date, startingFromNow: Bool, calendar: Calendar) {
        if repeating || !isDue(at: now) {
            scheduleNext(at: startingFromNow ? dateOneStepFromNow(now, calendar: calendar) : nextScheduledDate(after: now, calendar: calendar))
            timeZone = calendar.timeZone.identifier
        } else {
            enabled = false
            snoozedUntil = nil
        }
    }
}

extension CustomReminder {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        alternateTitle = try values.decodeIfPresent(String.self, forKey: .alternateTitle) ?? ""
        alternating = try values.decodeIfPresent(Bool.self, forKey: .alternating) ?? false
        alternate = try values.decodeIfPresent(Bool.self, forKey: .alternate) ?? false
        nextDue = try values.decodeIfPresent(Date.self, forKey: .nextDue) ?? Date()
        period = try values.decodeIfPresent(TimeInterval.self, forKey: .period) ?? 86_400
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        repeating = try values.decodeIfPresent(Bool.self, forKey: .repeating) ?? true
        chimeOnly = try values.decodeIfPresent(Bool.self, forKey: .chimeOnly) ?? false
        weekdays = try values.decodeIfPresent(Bool.self, forKey: .weekdays) ?? true
        weekends = try values.decodeIfPresent(Bool.self, forKey: .weekends) ?? true
        speak = try values.decodeIfPresent(Bool.self, forKey: .speak) ?? false
        silent = try values.decodeIfPresent(Bool.self, forKey: .silent) ?? false
        markOnChart = try values.decodeIfPresent(Bool.self, forKey: .markOnChart) ?? false
        snoozedUntil = try values.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        lastSnoozedFor = try values.decodeIfPresent(TimeInterval.self, forKey: .lastSnoozedFor) ?? 0
        lastFired = try values.decodeIfPresent(Date.self, forKey: .lastFired)
        firedTimes = try values.decodeIfPresent(Int.self, forKey: .firedTimes) ?? 0
        timeZone = try values.decodeIfPresent(String.self, forKey: .timeZone)
    }
}

// MARK: - Choices of the editor

/// How often a reminder comes, as the editor offers it. Any other period is "own".
enum CustomReminderFrequency: CaseIterable {
    case once, daily, everyThreeDays, weekly, own

    init(repeating: Bool, period: TimeInterval) {
        guard repeating else {
            self = .once
            return
        }
        switch period {
        case 86_400: self = .daily
        case 3 * 86_400: self = .everyThreeDays
        case 604_800: self = .weekly
        default: self = .own
        }
    }

    /// Nil where the choice leaves the period as it is.
    var period: TimeInterval? {
        switch self {
        case .daily: return 86_400
        case .everyThreeDays: return 3 * 86_400
        case .weekly: return 604_800
        case .once, .own: return nil
        }
    }
}

/// How a reminder alerts: three choices over the two stored switches.
enum CustomReminderAlertStyle: CaseIterable {
    /// Alerts again until it is answered.
    case untilAnswered
    /// One alert with a sound.
    case single
    /// No sound. Whether it comes again stays as stored (`chimeOnly`).
    case quiet

    init(_ reminder: CustomReminder) {
        self = reminder.silent ? .quiet : (reminder.chimeOnly ? .single : .untilAnswered)
    }

    func apply(to reminder: inout CustomReminder) {
        switch self {
        case .untilAnswered:
            reminder.chimeOnly = false
            reminder.silent = false
        case .single:
            reminder.chimeOnly = true
            reminder.silent = false
        case .quiet:
            reminder.silent = true
        }
    }
}

/// The days a reminder may come back on. Both switches off count as both on, as in `allowsDay`.
enum CustomReminderDays: CaseIterable {
    case every, weekdays, weekends

    init(_ reminder: CustomReminder) {
        self = reminder.weekdays == reminder.weekends ? .every : (reminder.weekdays ? .weekdays : .weekends)
    }

    func apply(to reminder: inout CustomReminder) {
        reminder.weekdays = self != .weekends
        reminder.weekends = self != .weekdays
    }
}

extension CustomReminder {
    /// The due times after `nextDue`, for the editor.
    func upcoming(_ count: Int, calendar: Calendar) -> [Date] {
        guard repeating else { return [] }
        var dates: [Date] = []
        var date = nextDue
        for _ in 0..<count {
            date = scheduledDate(following: date, calendar: calendar)
            dates.append(date)
        }
        return dates
    }
}

// MARK: - Settings

/// xDrip+ `reminders-all-disabled` + `reminders-restart-tomorrow` (as a pause that ends by itself) and
/// `reminders-at-night-disabled`.
struct CustomReminderSettings: Codable, Equatable {
    /// Nil while reminders run, `Date.distantFuture` until the person switches them on again.
    var pausedUntil: Date?
    var quietAtNight: Bool

    init(pausedUntil: Date? = nil, quietAtNight: Bool = false) {
        self.pausedUntil = pausedUntil
        self.quietAtNight = quietAtNight
    }

    func isPaused(at now: Date) -> Bool { (pausedUntil ?? .distantPast) > now }

    var pausesWithoutEnd: Bool { pausedUntil == Date.distantFuture }

    /// The next 10:00 after `now` (xDrip+ re-enables paused reminders when the hour is 10).
    static func nextMorning(after now: Date, calendar: Calendar) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: CustomReminderDefaults.resumeHour, minute: 0),
                          matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
    }
}

// MARK: - Plan

/// One notification the plan wants delivered.
struct PlannedCustomReminderNotification: Equatable {
    let identifier: String
    let reminderID: String
    let title: String
    /// The time the reminder was due, shown in the body.
    let dueDate: Date
    let fireDate: Date
    let isFollowUp: Bool
    /// Done and Snooze buttons: not for a chime.
    let needsAnswer: Bool
    let silent: Bool
    let speaks: Bool
}

enum CustomReminderPlanner {
    static let identifierPrefix = "customReminder."

    /// When an alert meant for `date` is delivered: not before a pause ends, not between midnight and 9 am when
    /// the night is quiet. Nil when reminders are paused with no end.
    static func delivery(of date: Date, settings: CustomReminderSettings, calendar: Calendar) -> Date? {
        var result = date
        if let paused = settings.pausedUntil, paused > result {
            guard paused != Date.distantFuture else { return nil }
            result = paused
        }
        if settings.quietAtNight, calendar.component(.hour, from: result) < CustomReminderDefaults.nightEndsAtHour {
            result = calendar.date(bySettingHour: CustomReminderDefaults.nightEndsAtHour, minute: 0, second: 0, of: result) ?? result
        }
        return result
    }

    static func identifier(reminderID: String, index: Int) -> String {
        identifierPrefix + reminderID + "." + String(index)
    }

    /// The notifications to have pending at `now`, soonest first. A reminder that needs an answer alerts at its due
    /// time (or when its snooze ends) and again after 10, 30, 60, 100 and 150 minutes; a chime alerts once, a repeating
    /// chime for its next few times. Alerts that would already be in the past are left out. At most
    /// `maximumPendingNotifications`: first alerts before follow-ups, sooner before later.
    static func plan(reminders: [CustomReminder], settings: CustomReminderSettings, now: Date, calendar: Calendar) -> [PlannedCustomReminderNotification] {
        var planned: [PlannedCustomReminderNotification] = []
        for reminder in reminders where reminder.enabled {
            if reminder.chimeOnly {
                var due = reminder.nextDue
                var alternate = reminder.alternate
                let count = reminder.repeating ? CustomReminderDefaults.chimeOccurrencesAhead : 1
                for index in 0..<count {
                    if index > 0 { due = reminder.scheduledDate(following: due, calendar: calendar) }
                    let other = reminder.alternateTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = reminder.alternating && alternate && !other.isEmpty ? other : reminder.title
                    if reminder.alternating { alternate.toggle() }
                    guard let fire = delivery(of: due, settings: settings, calendar: calendar), fire > now else { continue }
                    planned.append(PlannedCustomReminderNotification(
                        identifier: identifier(reminderID: reminder.id, index: index), reminderID: reminder.id, title: title,
                        dueDate: due, fireDate: fire, isFollowUp: false, needsAnswer: false, silent: reminder.silent, speaks: reminder.speak))
                }
            } else if let firstAlert = delivery(of: reminder.alertDate, settings: settings, calendar: calendar) {
                let offsets: [TimeInterval] = [0] + CustomReminderDefaults.followUpOffsets
                for (index, offset) in offsets.enumerated() {
                    guard let fire = delivery(of: firstAlert.addingTimeInterval(offset), settings: settings, calendar: calendar), fire > now else { continue }
                    planned.append(PlannedCustomReminderNotification(
                        identifier: identifier(reminderID: reminder.id, index: index), reminderID: reminder.id, title: reminder.currentTitle,
                        dueDate: reminder.nextDue, fireDate: fire, isFollowUp: index > 0, needsAnswer: true, silent: reminder.silent, speaks: reminder.speak))
                }
            }
        }
        let limit = CustomReminderDefaults.maximumPendingNotifications
        let primary = planned.filter { !$0.isFollowUp }.sorted(by: ordered)
        let followUps = planned.filter { $0.isFollowUp }.sorted(by: ordered)
        var kept = Array(primary.prefix(limit))
        kept.append(contentsOf: followUps.prefix(max(0, limit - kept.count)))
        return kept.sorted(by: ordered)
    }

    private static func ordered(_ a: PlannedCustomReminderNotification, _ b: PlannedCustomReminderNotification) -> Bool {
        a.fireDate == b.fireDate ? a.identifier < b.identifier : a.fireDate < b.fireDate
    }
}

/// A reminder that has just become due, found by `CustomReminderStore.advance`.
struct CustomReminderFiring: Equatable {
    let reminderID: String
    let title: String
    let dueDate: Date
    let markOnChart: Bool
}

// MARK: - Store

/// The reminders and their settings, as JSON in UserDefaults (part of settings backups; the delivery state is rebuilt
/// from them when the app opens).
final class CustomReminderStore {
    static let shared = CustomReminderStore()
    static let remindersKey = "customReminders"
    static let settingsKey = "customReminderSettings"

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var reminders: [CustomReminder] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    var settings: CustomReminderSettings {
        get {
            lock.lock()
            defer { lock.unlock() }
            return defaults.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(CustomReminderSettings.self, from: $0) }
                ?? CustomReminderSettings()
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.settingsKey)
        }
    }

    /// xDrip+ order: reminders that are still on first, then the soonest due.
    func sorted() -> [CustomReminder] {
        reminders.sorted { a, b in
            if a.enabled != b.enabled { return a.enabled }
            return a.nextDue < b.nextDue
        }
    }

    func reminder(id: String) -> CustomReminder? {
        reminders.first { $0.id == id }
    }

    func upsert(_ reminder: CustomReminder) {
        lock.lock()
        defer { lock.unlock() }
        var list = load()
        if let index = list.firstIndex(where: { $0.id == reminder.id }) {
            list[index] = reminder
        } else {
            list.append(reminder)
        }
        save(list)
    }

    func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        save(load().filter { $0.id != id })
    }

    /// Changes one reminder and returns it as saved; nil when there is no such reminder.
    @discardableResult
    func update(id: String, _ change: (inout CustomReminder) -> Void) -> CustomReminder? {
        lock.lock()
        defer { lock.unlock() }
        var list = load()
        guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
        change(&list[index])
        save(list)
        return list[index]
    }

    /// The reminder is answered ("Done"): see `CustomReminder.acknowledge`. A reminder a day or more overdue starts
    /// again from now unless `startingFromNow` says otherwise.
    @discardableResult
    func acknowledge(id: String, now: Date, startingFromNow: Bool? = nil, calendar: Calendar = .current) -> CustomReminder? {
        update(id: id) { reminder in
            let fromNow = startingFromNow ?? reminder.isOverdue(at: now)
            reminder.acknowledge(at: now, startingFromNow: fromNow, calendar: calendar)
        }
    }

    @discardableResult
    func snooze(id: String, now: Date, interval: TimeInterval? = nil) -> CustomReminder? {
        update(id: id) { reminder in
            reminder.snooze(for: interval ?? reminder.snoozeInterval, at: now)
        }
    }

    /// After a time zone change (`CustomReminder.follow`). Also records the zone of reminders that have none.
    func follow(_ calendar: Calendar, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        var list = load()
        let before = list
        for index in list.indices { list[index].follow(calendar, now: now) }
        if list != before { save(list) }
    }

    /// Catches up with the time that has passed while the app did not run: counts the reminders whose alert time
    /// has come (xDrip+ `notified`), moves a chime on to its next time or completes it. Returns the reminders that
    /// fell due since the last call.
    @discardableResult
    func advance(now: Date, calendar: Calendar = .current) -> [CustomReminderFiring] {
        lock.lock()
        defer { lock.unlock() }
        let settings = defaults.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(CustomReminderSettings.self, from: $0) }
            ?? CustomReminderSettings()
        var list = load()
        var firings: [CustomReminderFiring] = []
        var changed = false
        for index in list.indices {
            var reminder = list[index]
            guard reminder.enabled,
                  let fire = CustomReminderPlanner.delivery(of: reminder.alertDate, settings: settings, calendar: calendar),
                  fire <= now else { continue }
            if reminder.chimeOnly {
                firings.append(CustomReminderFiring(reminderID: reminder.id, title: reminder.currentTitle, dueDate: reminder.nextDue, markOnChart: reminder.markOnChart))
                reminder.firedTimes += 1
                reminder.lastFired = fire
                if reminder.repeating {
                    reminder.scheduleNext(at: reminder.nextScheduledDate(after: now, calendar: calendar))
                    reminder.timeZone = calendar.timeZone.identifier
                } else {
                    reminder.enabled = false
                    reminder.snoozedUntil = nil
                }
                list[index] = reminder
                changed = true
            } else if (reminder.lastFired ?? .distantPast) < fire {
                if (reminder.lastFired ?? .distantPast) < reminder.nextDue {
                    reminder.firedTimes += 1
                    firings.append(CustomReminderFiring(reminderID: reminder.id, title: reminder.currentTitle, dueDate: reminder.nextDue, markOnChart: reminder.markOnChart))
                }
                reminder.lastFired = fire
                list[index] = reminder
                changed = true
            }
        }
        if changed { save(list) }
        return firings
    }

    // MARK: storage (call with the lock held)

    private func load() -> [CustomReminder] {
        defaults.data(forKey: Self.remindersKey).flatMap { try? JSONDecoder().decode([CustomReminder].self, from: $0) } ?? []
    }

    private func save(_ list: [CustomReminder]) {
        defaults.set(try? JSONEncoder().encode(list), forKey: Self.remindersKey)
    }
}

// MARK: - Scheduler

/// Keeps the pending notifications in step with the plan and handles the notification buttons.
enum CustomReminderScheduler {
    static let categoryIdentifier = "customReminder.actions"
    static let doneActionIdentifier = "customReminder.action.done"
    static let snoozeActionIdentifier = "customReminder.action.snooze"
    static let reminderIDUserInfoKey = "customReminderID"
    static let speaksUserInfoKey = "customReminderSpeaks"

    /// The time zone the pending notifications were planned in.
    static let plannedTimeZoneKey = "customReminderPlannedTimeZone"

    private static let traceLog = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)
    private static let marksLock = NSLock()
    private static var pendingMarks: [CustomReminderFiring] = []
    private static let synthesizer = AVSpeechSynthesizer()

    /// Brings the stored reminders up to date and replaces the pending notifications with the plan. Call when the app
    /// opens, after any edit, and after a notification button. Chart notes (`markOnChart`) are written when a Core Data
    /// manager is given; until then they wait.
    static func refresh(now: Date = Date(), store: CustomReminderStore = .shared, center: UNUserNotificationCenter = .current(),
                        calendar: Calendar = .current, coreDataManager: CoreDataManager? = nil) {
        store.follow(calendar, now: now)
        UserDefaults.standard.set(calendar.timeZone.identifier, forKey: plannedTimeZoneKey)
        let firings = store.advance(now: now, calendar: calendar)
        queueMarks(firings)
        if let coreDataManager { writePendingMarks(coreDataManager) }

        let planned = CustomReminderPlanner.plan(reminders: store.reminders, settings: store.settings, now: now, calendar: calendar)
        registerCategory(center: center)
        center.getPendingNotificationRequests { pending in
            let stale = pending.map { $0.identifier }.filter { $0.hasPrefix(CustomReminderPlanner.identifierPrefix) }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            for item in planned {
                center.add(request(for: item, now: now), withCompletionHandler: nil)
            }
            trace("custom reminders: %{public}d notifications pending, %{public}d replaced", log: traceLog, category: ConstantsLog.categoryAlertManager,
                  type: .info, planned.count, stale.count)
        }
    }

    /// Plans again when the phone's time zone is no longer the one of the pending notifications. iOS does not wake
    /// the app for the change, so this also runs at every new reading.
    static func refreshIfTimeZoneChanged(coreDataManager: CoreDataManager?) {
        NSTimeZone.resetSystemTimeZone()
        guard UserDefaults.standard.string(forKey: plannedTimeZoneKey) != TimeZone.current.identifier else { return }
        refresh(coreDataManager: coreDataManager)
    }

    static func request(for item: PlannedCustomReminderNotification, now: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        let sameDay = Calendar.current.isDate(item.dueDate, inSameDayAs: item.fireDate)
        let dueText = sameDay ? item.dueDate.formatted(date: .omitted, time: .shortened) : item.dueDate.formatted(date: .abbreviated, time: .shortened)
        let format = item.isFollowUp
            ? CustomReminderTexts.text("notification.stillDue", "Still due since %@")
            : CustomReminderTexts.text("notification.due", "Due %@")
        content.body = String(format: format, dueText)
        if !item.silent { content.sound = .default }
        content.threadIdentifier = "customReminders"
        content.interruptionLevel = .active
        if item.needsAnswer { content.categoryIdentifier = categoryIdentifier }
        content.userInfo = [reminderIDUserInfoKey: item.reminderID, speaksUserInfoKey: item.speaks]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.fireDate.timeIntervalSince(now)), repeats: false)
        return UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)
    }

    private static func registerCategory(center: UNUserNotificationCenter) {
        center.getNotificationCategories { existing in
            guard !existing.contains(where: { $0.identifier == categoryIdentifier }) else { return }
            var categories = existing
            categories.insert(UNNotificationCategory(
                identifier: categoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: doneActionIdentifier, title: CustomReminderTexts.text("action.done", "Done"), options: []),
                    UNNotificationAction(identifier: snoozeActionIdentifier, title: CustomReminderTexts.text("action.snooze", "Snooze"), options: [])
                ],
                intentIdentifiers: [], options: []))
            center.setNotificationCategories(categories)
        }
    }

    // MARK: notification delegate

    /// How a reminder arriving while the app is open is shown; a reminder set to speak is read aloud.
    static func presentationOptions(for notification: UNNotification) -> UNNotificationPresentationOptions {
        let content = notification.request.content
        if content.userInfo[speaksUserInfoKey] as? Bool == true {
            say(content.title)
        }
        return content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    /// "Done" and "Snooze" (snooze time: the last one chosen for the reminder, else 30 minutes). Tapping the
    /// notification only opens the app. Returns false when the notification is not a custom reminder's.
    @discardableResult
    static func handle(_ response: UNNotificationResponse, coreDataManager: CoreDataManager?, store: CustomReminderStore = .shared) -> Bool {
        guard let id = response.notification.request.content.userInfo[reminderIDUserInfoKey] as? String else { return false }
        let now = Date()
        switch response.actionIdentifier {
        case doneActionIdentifier:
            store.acknowledge(id: id, now: now)
        case snoozeActionIdentifier:
            store.snooze(id: id, now: now)
        default:
            return true
        }
        removeDelivered(reminderID: id)
        refresh(now: now, store: store, coreDataManager: coreDataManager)
        return true
    }

    /// Takes the delivered notifications of a reminder out of the notification list once it is answered.
    static func removeDelivered(reminderID: String, center: UNUserNotificationCenter = .current()) {
        center.getDeliveredNotifications { delivered in
            let identifiers = delivered
                .filter { $0.request.content.userInfo[reminderIDUserInfoKey] as? String == reminderID }
                .map { $0.request.identifier }
            if !identifiers.isEmpty { center.removeDeliveredNotifications(withIdentifiers: identifiers) }
        }
    }

    // MARK: speech and chart notes

    private static func say(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.51
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first)
        synthesizer.speak(utterance)
    }

    private static func queueMarks(_ firings: [CustomReminderFiring]) {
        let marks = firings.filter { $0.markOnChart }
        guard !marks.isEmpty else { return }
        marksLock.lock()
        pendingMarks.append(contentsOf: marks)
        marksLock.unlock()
    }

    /// xDrip+ `graphicon`: a Note treatment at the time the reminder was due.
    private static func writePendingMarks(_ coreDataManager: CoreDataManager) {
        marksLock.lock()
        let marks = pendingMarks
        pendingMarks = []
        marksLock.unlock()
        guard !marks.isEmpty else { return }
        for mark in marks {
            _ = TreatmentEntry(date: mark.dueDate, value: 0, treatmentType: .Note, nightscoutEventType: ConstantsNightscout.noteEventType,
                               enteredBy: ConstantsHomeView.applicationName,
                               notes: String(format: CustomReminderTexts.text("chartNote", "Reminder: %@"), mark.title),
                               nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        }
        if coreDataManager.saveChanges() {
            UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
            UserDefaults.standard.nightscoutSyncRequired = true
        }
    }
}

// MARK: - Morning summary of the night

/// The morning summary of the night (fork feature, docs/custom-reminders.md): a silent notification with the night's
/// time in range, average, lowest, highest and lows. iOS cannot run code at the send time in a suspended app, so the
/// notification is scheduled in advance and replaced, with newer figures, at every new reading of the night. It is
/// therefore delivered even when readings stop, and then says up to when they came.
struct MorningSummarySettings: Codable, Equatable {
    static let key = "morningSummarySettings"

    var enabled = false
    /// Minutes after midnight.
    var nightStartMinutes = 23 * 60
    /// Minutes after midnight: when the summary is delivered, which is also the end of the night.
    var sendMinutes = 7 * 60

    static func load(from defaults: UserDefaults = .standard) -> MorningSummarySettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(MorningSummarySettings.self, from: $0) } ?? MorningSummarySettings()
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: MorningSummarySettings.key)
    }

    /// A time of day in minutes after midnight, as a date of today.
    static func timeOfDay(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    /// Shown on the settings row: the send time, or off.
    var rowValue: String {
        enabled ? MorningSummarySettings.timeOfDay(sendMinutes).formatted(date: .omitted, time: .shortened) : Texts_Common.off
    }
}

struct MorningSummaryNight: Equatable {
    let start: Date
    let send: Date
}

struct MorningSummary: Equatable {
    /// Share of readings in range, rounded as Home and Statistics round it.
    let inRangePercent: Int
    let averageMgDl: Double
    let lowestMgDl: Double
    let lowestAt: Date
    let highestMgDl: Double
    let highestAt: Date
    /// Episodes below the low limit; readings at most 15 minutes apart are one episode.
    let lowEpisodes: Int
    /// Time without readings (gaps over 15 minutes) between the start of the night and the last reading.
    let missing: TimeInterval
    let lastReading: Date
}

enum MorningSummaryPlanner {
    static let notificationIdentifier = "morningSummary.night"
    /// A longer pause between two readings counts as a gap.
    static let gapLimit: TimeInterval = 15 * 60
    /// Less than this much of the night with readings is not worth a summary.
    static let minimumCovered: TimeInterval = 3600
    /// Gaps adding up to less than this are not mentioned.
    static let reportedMissing: TimeInterval = 30 * 60
    /// Readings that stop this long before the send time are mentioned.
    static let reportedEarlyEnd: TimeInterval = 30 * 60
    /// A pending notification this close to its time is left alone: a replacement could miss the time.
    static let lockedBefore: TimeInterval = 60

    /// The night running at `now`: from the last `nightStartMinutes` before the next send time. Nil between the send
    /// time and the start of the next night.
    static func night(at now: Date, settings: MorningSummarySettings, calendar: Calendar) -> MorningSummaryNight? {
        let sendTime = DateComponents(hour: settings.sendMinutes / 60, minute: settings.sendMinutes % 60)
        guard let send = calendar.nextDate(after: now, matching: sendTime, matchingPolicy: .nextTime) else { return nil }
        func nightStart(onDayOf date: Date) -> Date? {
            calendar.date(bySettingHour: settings.nightStartMinutes / 60, minute: settings.nightStartMinutes % 60, second: 0, of: date)
        }
        // the night starts on the day of the send time when that is earlier, otherwise the day before
        var start = nightStart(onDayOf: send)
        if let sameDay = start, sameDay >= send {
            start = calendar.date(byAdding: .day, value: -1, to: send).flatMap { nightStart(onDayOf: $0) }
        }
        guard let start, start <= now else { return nil }
        return MorningSummaryNight(start: start, send: send)
    }

    /// The last night whose summary is already out at `now`.
    static func lastNight(before now: Date, settings: MorningSummarySettings, calendar: Calendar) -> MorningSummaryNight? {
        let sendTime = DateComponents(hour: settings.sendMinutes / 60, minute: settings.sendMinutes % 60)
        guard let send = calendar.nextDate(after: now, matching: sendTime, matchingPolicy: .nextTime, direction: .backward) else { return nil }
        return night(at: send.addingTimeInterval(-1), settings: settings, calendar: calendar)
    }

    /// - Parameters:
    ///   - readings: ascending.
    static func summary(readings: [(date: Date, mgDl: Double)], night: MorningSummaryNight, lowLimit: Double, highLimit: Double) -> MorningSummary? {
        let samples = readings.filter {
            $0.date >= night.start && $0.date <= night.send
                && $0.mgDl >= ConstantsGlucoseChart.absoluteMinimumChartValueInMgdl && $0.mgDl <= 450
        }
        guard let last = samples.last,
              let lowest = samples.min(by: { $0.mgDl < $1.mgDl }),
              let highest = samples.max(by: { $0.mgDl < $1.mgDl }) else { return nil }

        var missing: TimeInterval = 0
        var previous = night.start
        for sample in samples {
            let gap = sample.date.timeIntervalSince(previous)
            if gap > gapLimit { missing += gap }
            previous = sample.date
        }
        guard last.date.timeIntervalSince(night.start) - missing >= minimumCovered else { return nil }

        let values = samples.map { $0.mgDl }
        return MorningSummary(
            inRangePercent: GlucoseRangeDistribution(values: values, lowLimit: lowLimit, highLimit: highLimit).wholePercentages[1],
            averageMgDl: values.reduce(0, +) / Double(values.count),
            lowestMgDl: lowest.mgDl, lowestAt: lowest.date,
            highestMgDl: highest.mgDl, highestAt: highest.date,
            lowEpisodes: GlucoseReportInsights.episodeStarts(samples, threshold: lowLimit, isBelow: true).count,
            missing: missing, lastReading: last.date)
    }

    /// The notification text, one fact a line.
    static func body(_ summary: MorningSummary, night: MorningSummaryNight, lowLimit: Double, isMgDl: Bool) -> String {
        func value(_ mgDl: Double) -> String { mgDl.mgDlToMmolAndToString(mgDl: isMgDl) }
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

        let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        let average: String = value(summary.averageMgDl) + " " + unit
        var lines: [String] = []
        lines.append(String(format: CustomReminderTexts.text("summary.range", "In range %d%% · average %@"),
                            summary.inRangePercent, average))
        lines.append(String(format: CustomReminderTexts.text("summary.extremes", "Lowest %@ at %@ · highest %@ at %@"),
                            value(summary.lowestMgDl), time(summary.lowestAt), value(summary.highestMgDl), time(summary.highestAt)))
        if summary.lowEpisodes == 0 {
            lines.append(CustomReminderTexts.text("summary.noLows", "No lows"))
        } else {
            lines.append(String(format: CustomReminderTexts.text("summary.lows", "Lows below %@: %d"), value(lowLimit), summary.lowEpisodes))
        }
        if summary.missing >= reportedMissing {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .abbreviated
            formatter.allowedUnits = [.hour, .minute]
            lines.append(String(format: CustomReminderTexts.text("summary.missing", "No readings for %@"),
                                formatter.string(from: summary.missing) ?? ""))
        }
        if night.send.timeIntervalSince(summary.lastReading) > reportedEarlyEnd {
            lines.append(String(format: CustomReminderTexts.text("summary.until", "Readings until %@"), time(summary.lastReading)))
        }
        return lines.joined(separator: "\n")
    }
}

/// Keeps the pending morning summary up to date. Call `refresh` at every new reading.
@MainActor final class MorningSummaryScheduler {
    static let shared = MorningSummaryScheduler()

    private var bgReadingsAccessor: BgReadingsAccessor?
    private static let traceLog = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)

    func configure(bgReadingsAccessor: BgReadingsAccessor) {
        self.bgReadingsAccessor = bgReadingsAccessor
        refresh()
    }

    /// Call after the settings changed: drops the pending notification of the old times and plans again.
    func settingsChanged() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [MorningSummaryPlanner.notificationIdentifier])
        refresh()
    }

    /// The text of the last night's summary, for the settings screen. Nil without enough readings of that night.
    func lastNightText(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let bgReadingsAccessor,
              let night = MorningSummaryPlanner.lastNight(before: now, settings: MorningSummarySettings.load(), calendar: calendar) else { return nil }
        let readings = bgReadingsAccessor.getBgReadingsOldestFirst(after: night.start, through: night.send, limit: 5000)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        let range = UserDefaults.standard.timeInRangeType
        guard let summary = MorningSummaryPlanner.summary(readings: readings, night: night, lowLimit: range.lowerLimitInMgDl,
                                                          highLimit: range.higherLimitInMgDl) else { return nil }
        return MorningSummaryPlanner.body(summary, night: night, lowLimit: range.lowerLimitInMgDl,
                                          isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
    }

    func refresh(now: Date = Date(), calendar: Calendar = .current) {
        let settings = MorningSummarySettings.load()
        let center = UNUserNotificationCenter.current()
        guard settings.enabled else {
            center.removePendingNotificationRequests(withIdentifiers: [MorningSummaryPlanner.notificationIdentifier])
            return
        }
        // between nights there is nothing to plan, and the delivered summary stays in the list
        guard let bgReadingsAccessor,
              let night = MorningSummaryPlanner.night(at: now, settings: settings, calendar: calendar),
              night.send.timeIntervalSince(now) > MorningSummaryPlanner.lockedBefore else { return }

        let readings = bgReadingsAccessor.getBgReadingsOldestFirst(after: night.start, through: now, limit: 5000)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        let range = UserDefaults.standard.timeInRangeType
        let lowLimit = range.lowerLimitInMgDl
        guard let summary = MorningSummaryPlanner.summary(readings: readings, night: night, lowLimit: lowLimit,
                                                          highLimit: range.higherLimitInMgDl) else { return }

        let content = UNMutableNotificationContent()
        content.title = CustomReminderTexts.text("summary.title", "Night summary")
        content.body = MorningSummaryPlanner.body(summary, night: night, lowLimit: lowLimit,
                                                  isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        // no sound: the summary must not wake anyone
        content.interruptionLevel = .active
        content.threadIdentifier = "morningSummary"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: night.send.timeIntervalSince(now), repeats: false)
        // the same identifier replaces the notification planned at the previous reading
        center.add(UNNotificationRequest(identifier: MorningSummaryPlanner.notificationIdentifier, content: content, trigger: trigger),
                   withCompletionHandler: nil)
        trace("morning summary planned in %{public}d minutes", log: Self.traceLog, category: ConstantsLog.categoryAlertManager,
              type: .debug, Int(night.send.timeIntervalSince(now) / 60))
    }
}
