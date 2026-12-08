//
//  CustomRemindersTests.swift
//  xdripTests
//
//  Custom reminders (CustomReminders.swift): period units, the schedule arithmetic of xDrip+ `Reminder`, snooze and
//  "done", the notification plan, catching up with the time the app did not run, the store. Expected values come from
//  tools/custom_reminders_reference.py (a Python port of the same logic, UTC), not from reading the Swift.
//

import XCTest
@testable import xdrip

final class CustomRemindersTests: XCTestCase {
    /// 2026-12-08 12:00 UTC, a Tuesday.
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func reminder(_ id: String = "r1", due offset: TimeInterval, period: TimeInterval = 86_400) -> CustomReminder {
        var reminder = CustomReminder.make(title: "T", period: period, now: now, id: id)
        reminder.nextDue = now.addingTimeInterval(offset)
        return reminder
    }

    private func seconds(_ date: Date) -> TimeInterval { date.timeIntervalSince(now) }

    private func makeStore() throws -> CustomReminderStore {
        let name = "CustomRemindersTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return CustomReminderStore(defaults: defaults)
    }

    // MARK: units

    private func assertSplit(_ period: TimeInterval, _ value: Int, _ unit: CustomReminderUnit, line: UInt = #line) {
        let result = CustomReminderUnit.split(period)
        XCTAssertEqual(result.value, value, line: line)
        XCTAssertEqual(result.unit, unit, line: line)
    }

    func testPeriodSplitUsesTheLargestWholeUnit() {
        assertSplit(18_000, 5, .hours)
        assertSplit(259_200, 3, .days)
        assertSplit(1_209_600, 2, .weeks)
        assertSplit(604_800, 1, .weeks)
        assertSplit(5_400, 90, .minutes)
        assertSplit(30, 1, .minutes)
        assertSplit(129_600, 36, .hours)
        XCTAssertEqual(CustomReminderUnit.seconds(value: 3, unit: .days), 259_200)
        XCTAssertEqual(CustomReminderUnit.seconds(value: 0, unit: .hours), 3_600)
    }

    // MARK: schedule arithmetic

    func testNextScheduledDateIsTheFirstTimeInTheSeriesNotInThePast() {
        XCTAssertEqual(seconds(reminder(due: -2.5 * 86_400).nextScheduledDate(after: now, calendar: utc)), 43_200)
        XCTAssertEqual(seconds(reminder(due: 3 * 3_600).nextScheduledDate(after: now, calendar: utc)), 97_200)
        XCTAssertEqual(seconds(reminder(due: -86_400).nextScheduledDate(after: now, calendar: utc)), 0)
    }

    func testWeekdaysAndWeekendsMoveTheNextTimeToAnAllowedDay() {
        let friday = Date(timeIntervalSince1970: 1_796_979_600)
        var weekdaysOnly = reminder(due: 0)
        weekdaysOnly.nextDue = friday
        weekdaysOnly.weekends = false
        // Friday 09:00 + 1 day is Saturday: Monday 2026-12-14 09:00.
        XCTAssertEqual(weekdaysOnly.nextScheduledDate(after: friday.addingTimeInterval(1), calendar: utc).timeIntervalSince1970, 1_797_238_800)

        var weekendsOnly = weekdaysOnly
        weekendsOnly.weekends = true
        weekendsOnly.weekdays = false
        XCTAssertEqual(weekendsOnly.nextScheduledDate(after: friday.addingTimeInterval(1), calendar: utc).timeIntervalSince1970, 1_797_066_000)

        var neither = weekdaysOnly
        neither.weekdays = false
        neither.weekends = false
        XCTAssertEqual(neither.nextScheduledDate(after: friday.addingTimeInterval(1), calendar: utc).timeIntervalSince(friday), 86_400)
    }

    func testSnoozeAndPostpone() throws {
        var due = reminder(due: -600)
        due.snooze(for: 1_800, at: now)
        XCTAssertEqual(seconds(try XCTUnwrap(due.snoozedUntil)), 1_800)
        XCTAssertEqual(due.lastSnoozedFor, 1_800)
        XCTAssertEqual(due.snoozeInterval, 1_800)

        var notYetDue = reminder(due: 7_200)
        notYetDue.snooze(for: 1_800, at: now)
        XCTAssertEqual(seconds(try XCTUnwrap(notYetDue.snoozedUntil)), 9_000)

        XCTAssertEqual(reminder(due: 0).snoozeInterval, 1_800, "default snooze is 30 minutes")
    }

    func testDoneMovesARepeatingReminderOnAndCompletesADueOneOff() {
        var keeping = reminder(due: -3_600)
        keeping.alternating = true
        keeping.acknowledge(at: now, startingFromNow: false, calendar: utc)
        XCTAssertEqual(seconds(keeping.nextDue), 82_800)
        XCTAssertTrue(keeping.alternate, "the alternate title is used from the next time")
        XCTAssertNil(keeping.snoozedUntil)

        var fromNow = reminder(due: -3 * 86_400)
        fromNow.acknowledge(at: now, startingFromNow: true, calendar: utc)
        XCTAssertEqual(seconds(fromNow.nextDue), 86_400)

        var oneOff = reminder(due: -3_600)
        oneOff.repeating = false
        oneOff.acknowledge(at: now, startingFromNow: false, calendar: utc)
        XCTAssertFalse(oneOff.enabled)

        var notDueOneOff = reminder(due: 3_600)
        notDueOneOff.repeating = false
        notDueOneOff.acknowledge(at: now, startingFromNow: false, calendar: utc)
        XCTAssertTrue(notDueOneOff.enabled)
        XCTAssertEqual(seconds(notDueOneOff.nextDue), 90_000)
    }

    func testCurrentTitleAlternatesOnlyWhenAnAlternateIsTyped() {
        var item = reminder(due: 0)
        item.title = "Left"
        item.alternateTitle = "Right"
        item.alternating = true
        XCTAssertEqual(item.currentTitle, "Left")
        item.alternate = true
        XCTAssertEqual(item.currentTitle, "Right")
        item.alternateTitle = "  "
        XCTAssertEqual(item.currentTitle, "Left")
        item.alternateTitle = "Right"
        item.alternating = false
        XCTAssertEqual(item.currentTitle, "Left")
    }

    // MARK: plan

    func testPlanSchedulesTheAlertAndFiveFollowUps() {
        let plan = CustomReminderPlanner.plan(reminders: [reminder(due: 3_600)], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(plan.map { seconds($0.fireDate) }, [3_600, 4_200, 5_400, 7_200, 9_600, 12_600])
        XCTAssertEqual(plan.map { $0.identifier }, (0...5).map { "customReminder.r1.\($0)" })
        XCTAssertEqual(plan.map { $0.isFollowUp }, [false, true, true, true, true, true])
        XCTAssertTrue(plan.allSatisfy { $0.needsAnswer && seconds($0.dueDate) == 3_600 })
    }

    func testPlanHoldsAlertsUntilMorningWhenTheNightIsQuiet() {
        let due = Date(timeIntervalSince1970: 1_796_787_000) // 2026-12-09 03:30
        var item = reminder(due: 0)
        item.nextDue = due
        let plan = CustomReminderPlanner.plan(reminders: [item], settings: CustomReminderSettings(quietAtNight: true), now: now, calendar: utc)
        // 09:00, then 09:10, 09:30, 10:00, 10:40, 11:30.
        XCTAssertEqual(plan.map { $0.fireDate.timeIntervalSince1970 },
                       [1_796_806_800, 1_796_807_400, 1_796_808_600, 1_796_810_400, 1_796_812_800, 1_796_815_800])
        let loud = CustomReminderPlanner.plan(reminders: [item], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(loud.first?.fireDate.timeIntervalSince1970, 1_796_787_000)
    }

    func testPlanWaitsForAPauseToEnd() {
        let morning = Date(timeIntervalSince1970: 1_796_810_400) // 2026-12-09 10:00
        let settings = CustomReminderSettings(pausedUntil: morning)
        let plan = CustomReminderPlanner.plan(reminders: [reminder(due: 3_600)], settings: settings, now: now, calendar: utc)
        XCTAssertEqual(plan.map { $0.fireDate.timeIntervalSince1970 },
                       [1_796_810_400, 1_796_811_000, 1_796_812_200, 1_796_814_000, 1_796_816_400, 1_796_819_400])

        let forever = CustomReminderSettings(pausedUntil: Date.distantFuture)
        XCTAssertTrue(CustomReminderPlanner.plan(reminders: [reminder(due: 3_600)], settings: forever, now: now, calendar: utc).isEmpty)
    }

    func testPlanKeepsOnlyTheFollowUpsStillAhead() {
        let overdue = CustomReminderPlanner.plan(reminders: [reminder(due: -7_200)], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(overdue.map { seconds($0.fireDate) }, [1_800])
        XCTAssertEqual(overdue.map { $0.identifier }, ["customReminder.r1.5"])

        var snoozed = reminder(due: -7_200)
        snoozed.snoozedUntil = now.addingTimeInterval(1_800)
        let plan = CustomReminderPlanner.plan(reminders: [snoozed], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(plan.map { seconds($0.fireDate) }, [1_800, 2_400, 3_600, 5_400, 7_800, 10_800])
        XCTAssertEqual(plan.first?.isFollowUp, false)
    }

    func testPlanOfAChimeNeedsNoAnswerAndAlternatesTitles() {
        var chime = reminder("c1", due: 3_600)
        chime.chimeOnly = true
        chime.title = "A"
        chime.alternateTitle = "B"
        chime.alternating = true
        let plan = CustomReminderPlanner.plan(reminders: [chime], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(plan.map { seconds($0.fireDate) }, [3_600, 90_000, 176_400, 262_800, 349_200, 435_600])
        XCTAssertEqual(plan.map { $0.title }, ["A", "B", "A", "B", "A", "B"])
        XCTAssertTrue(plan.allSatisfy { !$0.needsAnswer && !$0.isFollowUp })

        var oneOff = reminder("c3", due: 7_200)
        oneOff.chimeOnly = true
        oneOff.repeating = false
        let single = CustomReminderPlanner.plan(reminders: [oneOff], settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(single.map { seconds($0.fireDate) }, [7_200])
    }

    func testPlanOfAChimeSkipsDaysItDoesNotRunOn() {
        let friday = Date(timeIntervalSince1970: 1_796_979_600) // 2026-12-11 09:00
        var chime = reminder("c2", due: 0)
        chime.nextDue = friday
        chime.chimeOnly = true
        chime.weekends = false
        let beforeIt = friday.addingTimeInterval(-3_600)
        let plan = CustomReminderPlanner.plan(reminders: [chime], settings: CustomReminderSettings(), now: beforeIt, calendar: utc)
        XCTAssertEqual(plan.map { $0.fireDate.timeIntervalSince1970 },
                       [1_796_979_600, 1_797_238_800, 1_797_325_200, 1_797_411_600, 1_797_498_000, 1_797_584_400])
    }

    func testPlanSkipsDisabledReminders() {
        var off = reminder(due: 3_600)
        off.enabled = false
        XCTAssertTrue(CustomReminderPlanner.plan(reminders: [off], settings: CustomReminderSettings(), now: now, calendar: utc).isEmpty)
    }

    func testPlanKeepsFirstAlertsBeforeFollowUpsWithinTheLimit() {
        let ten = (0..<10).map { reminder("m\($0)", due: Double($0 + 1) * 3_600) }
        let plan = CustomReminderPlanner.plan(reminders: ten, settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(plan.count, 40)
        XCTAssertEqual(plan.filter { $0.isFollowUp }.count, 30)
        XCTAssertEqual(plan.filter { !$0.isFollowUp }.count, 10)
        XCTAssertEqual(plan.last.map { seconds($0.fireDate) }, 36_000)
        XCTAssertEqual(plan.last?.identifier, "customReminder.m9.0")

        let fifty = (0..<50).map { reminder(String(format: "m%02d", $0), due: Double($0 + 1) * 60) }
        let crowded = CustomReminderPlanner.plan(reminders: fifty, settings: CustomReminderSettings(), now: now, calendar: utc)
        XCTAssertEqual(crowded.count, 40)
        XCTAssertTrue(crowded.allSatisfy { !$0.isFollowUp })
        XCTAssertEqual(crowded.last.map { seconds($0.fireDate) }, 2_400)
        XCTAssertEqual(crowded.last?.identifier, "customReminder.m39.0")
    }

    func testNextMorningIsTheNextTenOClock() {
        let nextMorning: (TimeInterval) -> TimeInterval = { start in
            CustomReminderSettings.nextMorning(after: Date(timeIntervalSince1970: start), calendar: self.utc).timeIntervalSince1970
        }
        XCTAssertEqual(nextMorning(1_796_731_200), 1_796_810_400) // 12:00 -> tomorrow 10:00
        XCTAssertEqual(nextMorning(1_796_716_800), 1_796_724_000) // 08:00 -> today 10:00
        XCTAssertEqual(nextMorning(1_796_724_000), 1_796_810_400) // exactly 10:00 -> tomorrow 10:00
    }

    // MARK: catching up

    func testAdvanceCountsADueReminderOnceAndReturnsItsFiring() throws {
        let store = try makeStore()
        store.upsert(reminder(due: -3_600))
        let first = store.advance(now: now, calendar: utc)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.reminderID, "r1")
        XCTAssertEqual(seconds(try XCTUnwrap(first.first?.dueDate)), -3_600)
        let saved = try XCTUnwrap(store.reminder(id: "r1"))
        XCTAssertEqual(saved.firedTimes, 1)
        XCTAssertEqual(seconds(try XCTUnwrap(saved.lastFired)), -3_600)
        XCTAssertTrue(store.advance(now: now, calendar: utc).isEmpty)
        XCTAssertEqual(store.reminder(id: "r1")?.firedTimes, 1)
    }

    func testAdvanceMovesARepeatingChimeOnAndCompletesAOneOffChime() throws {
        let store = try makeStore()
        var repeating = reminder("a", due: -7_200)
        repeating.chimeOnly = true
        var oneOff = reminder("b", due: -7_200)
        oneOff.chimeOnly = true
        oneOff.repeating = false
        store.upsert(repeating)
        store.upsert(oneOff)
        let firings = store.advance(now: now, calendar: utc)
        XCTAssertEqual(Set(firings.map { $0.reminderID }), ["a", "b"])
        let a = try XCTUnwrap(store.reminder(id: "a"))
        XCTAssertEqual(a.firedTimes, 1)
        XCTAssertEqual(seconds(a.nextDue), 79_200)
        XCTAssertTrue(a.enabled)
        let b = try XCTUnwrap(store.reminder(id: "b"))
        XCTAssertFalse(b.enabled)
        XCTAssertEqual(b.firedTimes, 1)
    }

    func testAdvanceDoesNotCountASnoozedReminderAgain() throws {
        let store = try makeStore()
        var snoozed = reminder(due: -3_600)
        snoozed.lastFired = snoozed.nextDue
        snoozed.firedTimes = 1
        snoozed.snoozedUntil = now.addingTimeInterval(-600)
        store.upsert(snoozed)
        XCTAssertTrue(store.advance(now: now, calendar: utc).isEmpty)
        let saved = try XCTUnwrap(store.reminder(id: "r1"))
        XCTAssertEqual(saved.firedTimes, 1)
        XCTAssertEqual(seconds(try XCTUnwrap(saved.lastFired)), -600)
    }

    func testAdvanceCountsTheAlertWhenTheQuietNightEnds() throws {
        let store = try makeStore()
        store.settings = CustomReminderSettings(quietAtNight: true)
        var item = reminder(due: 0)
        item.nextDue = Date(timeIntervalSince1970: 1_796_698_800) // 2026-12-08 03:00
        store.upsert(item)
        XCTAssertTrue(store.advance(now: Date(timeIntervalSince1970: 1_796_706_000), calendar: utc).isEmpty, "05:00 is still night")
        XCTAssertEqual(store.reminder(id: "r1")?.firedTimes, 0)
        let firings = store.advance(now: Date(timeIntervalSince1970: 1_796_722_200), calendar: utc) // 09:30
        XCTAssertEqual(firings.count, 1)
        XCTAssertEqual(firings.first?.dueDate.timeIntervalSince1970, 1_796_698_800)
        XCTAssertEqual(store.reminder(id: "r1")?.lastFired?.timeIntervalSince1970, 1_796_720_400) // 09:00
    }

    // MARK: store

    func testStoreSortsRemindersThatAreOnFirstThenBySoonestDue() throws {
        let store = try makeStore()
        var off = reminder("off", due: -100)
        off.enabled = false
        store.upsert(off)
        store.upsert(reminder("later", due: 7_200))
        store.upsert(reminder("sooner", due: 3_600))
        XCTAssertEqual(store.sorted().map { $0.id }, ["sooner", "later", "off"])
        store.remove(id: "later")
        XCTAssertEqual(store.reminders.count, 2)
    }

    func testStoreAcknowledgeAndSnoozeSaveTheChange() throws {
        let store = try makeStore()
        store.upsert(reminder(due: -3_600))
        let snoozed = try XCTUnwrap(store.snooze(id: "r1", now: now, interval: 600))
        XCTAssertEqual(seconds(try XCTUnwrap(snoozed.snoozedUntil)), 600)
        let done = try XCTUnwrap(store.acknowledge(id: "r1", now: now, calendar: utc))
        XCTAssertEqual(seconds(done.nextDue), 82_800)
        XCTAssertNil(done.snoozedUntil)
        XCTAssertNil(store.acknowledge(id: "missing", now: now, calendar: utc))
    }

    func testAnOverdueReminderStartsFromNowWhenDoneWithoutAChoice() throws {
        let store = try makeStore()
        store.upsert(reminder(due: -3 * 86_400))
        let done = try XCTUnwrap(store.acknowledge(id: "r1", now: now, calendar: utc))
        XCTAssertEqual(seconds(done.nextDue), 86_400)
    }

    func testStoreRoundTripsAndFillsMissingFieldsWithDefaults() throws {
        let store = try makeStore()
        var item = reminder(due: 3_600)
        item.title = "Change site"
        item.alternateTitle = "Other side"
        item.alternating = true
        item.markOnChart = true
        store.upsert(item)
        XCTAssertEqual(store.reminder(id: "r1"), item)

        let sparse = try JSONDecoder().decode(CustomReminder.self, from: Data(#"{"id":"x","title":"t"}"#.utf8))
        XCTAssertEqual(sparse.id, "x")
        XCTAssertEqual(sparse.title, "t")
        XCTAssertTrue(sparse.enabled)
        XCTAssertTrue(sparse.repeating)
        XCTAssertTrue(sparse.weekdays && sparse.weekends)
        XCTAssertFalse(sparse.chimeOnly)
        XCTAssertEqual(sparse.period, 86_400)
        XCTAssertNil(sparse.snoozedUntil)

        store.settings = CustomReminderSettings(pausedUntil: Date.distantFuture, quietAtNight: true)
        XCTAssertEqual(store.settings.pausedUntil, Date.distantFuture)
        XCTAssertTrue(store.settings.pausesWithoutEnd)
        XCTAssertTrue(store.settings.quietAtNight)
    }
}
