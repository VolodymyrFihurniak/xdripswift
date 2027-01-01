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

    // MARK: time zone changes

    private func calendar(_ identifier: String) throws -> Calendar {
        var calendar = utc
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
        return calendar
    }

    /// Daily at 22:00 on 2026-12-08 in Kyiv (20:00 UTC), eight hours after `now`.
    private func kyivEvening(_ offset: TimeInterval = 28_800, period: TimeInterval = 86_400) -> CustomReminder {
        var item = reminder(due: offset, period: period)
        item.timeZone = "Europe/Kyiv"
        return item
    }

    func testAWholeDayPeriodKeepsItsTimeOfDayInTheNewTimeZone() throws {
        var west = kyivEvening()
        west.follow(try calendar("Europe/London"), now: now)
        XCTAssertEqual(seconds(west.nextDue), 36_000)
        XCTAssertEqual(west.timeZone, "Europe/London")

        var east = kyivEvening()
        east.follow(try calendar("Asia/Tokyo"), now: now)
        XCTAssertEqual(seconds(east.nextDue), 3_600)
        XCTAssertEqual(east.timeZone, "Asia/Tokyo")
    }

    func testATimeThatHasPassedInTheNewZoneIsNotSkipped() throws {
        let tokyo = try calendar("Asia/Tokyo")
        var item = kyivEvening()
        // 14:00 UTC is 23:00 in Tokyo: 22:00 is gone, the alert stays where it was.
        item.follow(tokyo, now: now.addingTimeInterval(7_200))
        XCTAssertEqual(seconds(item.nextDue), 28_800)
        XCTAssertEqual(item.timeZone, "Europe/Kyiv")
        XCTAssertEqual(seconds(item.scheduledDate(following: item.nextDue, calendar: tokyo)), 90_000)
        // answered at 20:05 UTC: the next one is at 22:00 Tokyo time
        item.acknowledge(at: now.addingTimeInterval(29_100), startingFromNow: false, calendar: tokyo)
        XCTAssertEqual(seconds(item.nextDue), 90_000)
        XCTAssertEqual(item.timeZone, "Asia/Tokyo")
    }

    func testAReminderAlreadyDueKeepsItsMomentAndTheNextOneFollows() throws {
        let london = try calendar("Europe/London")
        var item = kyivEvening(-57_600)
        item.follow(london, now: now)
        XCTAssertEqual(seconds(item.nextDue), -57_600)
        item.acknowledge(at: now, startingFromNow: false, calendar: london)
        XCTAssertEqual(seconds(item.nextDue), 36_000)
    }

    func testAShorterPeriodIsAnIntervalAndDoesNotMove() throws {
        var item = kyivEvening(period: 12 * 3_600)
        item.follow(try calendar("Asia/Tokyo"), now: now)
        XCTAssertEqual(seconds(item.nextDue), 28_800)
        XCTAssertEqual(item.timeZone, "Asia/Tokyo")
    }

    func testAPostponementMovesWithItsDueTime() throws {
        var item = kyivEvening()
        item.snooze(for: 1_800, at: now)
        XCTAssertEqual(seconds(try XCTUnwrap(item.snoozedUntil)), 30_600)
        item.follow(try calendar("Europe/London"), now: now)
        XCTAssertEqual(seconds(item.nextDue), 36_000)
        XCTAssertEqual(seconds(try XCTUnwrap(item.snoozedUntil)), 37_800)
    }

    func testAReminderWithoutAZoneOnlyRecordsIt() throws {
        var item = reminder(due: 28_800)
        item.follow(try calendar("Europe/London"), now: now)
        XCTAssertEqual(seconds(item.nextDue), 28_800)
        XCTAssertEqual(item.timeZone, "Europe/London")
    }

    func testADailyReminderKeepsItsTimeAcrossAClockChange() throws {
        // 22:00 on 2027-03-27 in Kyiv; the clocks go forward that night, so the next one is 23 hours later.
        var item = reminder(due: 0)
        item.nextDue = Date(timeIntervalSince1970: 1_806_177_600)
        let next = item.nextScheduledDate(after: item.nextDue.addingTimeInterval(1), calendar: try calendar("Europe/Kyiv"))
        XCTAssertEqual(next.timeIntervalSince(item.nextDue), 82_800)
    }

    func testTheStoreSavesTheNewTimesAfterATimeZoneChange() throws {
        let store = try makeStore()
        store.upsert(kyivEvening())
        store.follow(try calendar("Europe/London"), now: now)
        let saved = try XCTUnwrap(store.reminder(id: "r1"))
        XCTAssertEqual(seconds(saved.nextDue), 36_000)
        XCTAssertEqual(saved.timeZone, "Europe/London")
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

/// The morning summary of the night (`MorningSummaryPlanner` in CustomReminders.swift). Expected values come from
/// tools/morning_summary_reference.py (a Python port), not from reading the Swift.
final class MorningSummaryTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// 2026-12-08 23:00 to 2026-12-09 07:00 UTC.
    private let night = MorningSummaryNight(start: Date(timeIntervalSince1970: 1_796_770_800),
                                            send: Date(timeIntervalSince1970: 1_796_799_600))

    private func reading(_ minute: Int, _ mgDl: Double) -> (date: Date, mgDl: Double) {
        (date: night.start.addingTimeInterval(Double(minute) * 60), mgDl: mgDl)
    }

    private func summary(_ readings: [(date: Date, mgDl: Double)]) -> MorningSummary? {
        MorningSummaryPlanner.summary(readings: readings, night: night, lowLimit: 70, highLimit: 180)
    }

    private func assertNight(_ now: TimeInterval, _ expected: (start: TimeInterval, send: TimeInterval)?,
                             start: Int = 23 * 60, send: Int = 7 * 60, calendar: Calendar? = nil, line: UInt = #line) {
        let settings = MorningSummarySettings(enabled: true, nightStartMinutes: start, sendMinutes: send)
        let result = MorningSummaryPlanner.night(at: Date(timeIntervalSince1970: now), settings: settings, calendar: calendar ?? utc)
        XCTAssertEqual(result?.start.timeIntervalSince1970, expected?.start, line: line)
        XCTAssertEqual(result?.send.timeIntervalSince1970, expected?.send, line: line)
    }

    func testTheNightRunsFromTheStartTimeToTheSendTime() {
        assertNight(1_796_731_200, nil)
        assertNight(1_796_772_600, (1_796_770_800, 1_796_799_600))
        assertNight(1_796_785_200, (1_796_770_800, 1_796_799_600))
        // at the send time the next summary belongs to the night that starts in the evening
        assertNight(1_796_799_600, nil)
        // both times on the same day
        assertNight(1_796_792_400, (1_796_778_000, 1_796_806_800), start: 60, send: 9 * 60)
    }

    func testTheNightKeepsItsClockTimesOverTheChangeToSummerTime() throws {
        var kyiv = Calendar(identifier: .gregorian)
        kyiv.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Kyiv"))
        // 2027-03-28 01:00 local: the night is seven hours long
        assertNight(1_806_188_400, (1_806_181_200, 1_806_206_400), calendar: kyiv)
    }

    func testSummaryOfANightWithAGapAndTwoLows() throws {
        let values: [Int: Double] = [60: 60, 65: 60, 70: 60, 75: 60, 200: 210, 300: 65, 305: 65, 400: 181]
        let minutes: [Int] = Array(stride(from: 5, through: 470, by: 5)).filter { $0 <= 120 || $0 >= 180 }
        let readings = minutes.map { reading($0, values[$0] ?? 110) }
        let result = try XCTUnwrap(summary(readings))

        XCTAssertEqual(result.inRangePercent, 90)
        XCTAssertEqual(result.averageMgDl, 108.56626506024097, accuracy: 1e-9)
        XCTAssertEqual(result.lowestMgDl, 60)
        XCTAssertEqual(result.lowestAt.timeIntervalSince(night.start), 3_600)
        XCTAssertEqual(result.highestMgDl, 210)
        XCTAssertEqual(result.highestAt.timeIntervalSince(night.start), 12_000)
        XCTAssertEqual(result.lowEpisodes, 2)
        XCTAssertEqual(result.missing, 3_600)
        XCTAssertEqual(result.lastReading.timeIntervalSince(night.start), 28_200)

        // in range and average, the extremes, the lows and the gap; the readings lasted until the end
        let lines = MorningSummaryPlanner.body(result, night: night, lowLimit: 70, isMgDl: true).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].contains("90"))
        XCTAssertTrue(lines[0].contains("109"))
        XCTAssertTrue(lines[1].contains("60"))
        XCTAssertTrue(lines[1].contains("210"))
        XCTAssertTrue(lines[2].contains("70"))
    }

    func testReadingsThatStopEarlyAreMentioned() throws {
        let readings = stride(from: 5, through: 60, by: 5).map { reading($0, 100) }
        let result = try XCTUnwrap(summary(readings))
        XCTAssertEqual(result.lowEpisodes, 0)
        XCTAssertEqual(result.missing, 0)

        // in range and average, the extremes, no lows, and until when the readings came
        let lines = MorningSummaryPlanner.body(result, night: night, lowLimit: 70, isMgDl: true).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 4)
    }

    func testAnHourOfReadingsIsNeeded() {
        XCTAssertNil(summary(stride(from: 5, through: 55, by: 5).map { reading($0, 100) }))
        XCTAssertEqual(summary(stride(from: 5, through: 60, by: 5).map { reading($0, 100) })?.lastReading.timeIntervalSince(night.start), 3_600)
        XCTAssertNil(summary([]))
    }

    func testOnlyGapsOverFifteenMinutesCount() throws {
        let result = try XCTUnwrap(summary([0, 15, 30, 45, 60, 76, 90].map { reading($0, 100) }))
        XCTAssertEqual(result.missing, 960)
    }

    func testValuesOutsideTheSensorRangeAndOutsideTheNightAreLeftOut() throws {
        var readings = [reading(-5, 50)]
        readings.append(contentsOf: stride(from: 0, through: 60, by: 10).map { reading($0, 100) })
        readings.append(contentsOf: [reading(65, 30), reading(70, 500), reading(540, 40)])
        let result = try XCTUnwrap(summary(readings))
        XCTAssertEqual(result.averageMgDl, 100)
        XCTAssertEqual(result.lowestMgDl, 100)
        XCTAssertEqual(result.lowEpisodes, 0)
        XCTAssertEqual(result.lastReading.timeIntervalSince(night.start), 3_600)
    }

    func testPercentagesAreRoundedAsOnHome() throws {
        let values: [(Int, Double)] = [(0, 60), (10, 100), (20, 200), (30, 100), (40, 100), (50, 100), (60, 100)]
        let result = try XCTUnwrap(summary(values.map { reading($0.0, $0.1) }))
        // 14.3 / 71.4 / 14.3 %: the largest remainder gets the missing point, so 72 and not 71
        XCTAssertEqual(result.inRangePercent, 72)
    }

    func testSettingsAreOffUntilTheyAreSaved() throws {
        let name = "MorningSummaryTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        XCTAssertEqual(MorningSummarySettings.load(from: defaults), MorningSummarySettings(enabled: false, nightStartMinutes: 1_380, sendMinutes: 420))

        let saved = MorningSummarySettings(enabled: true, nightStartMinutes: 1_320, sendMinutes: 450)
        saved.save(to: defaults)
        XCTAssertEqual(MorningSummarySettings.load(from: defaults), saved)
    }
}

/// The choices of the editor and the words of the list.
final class CustomReminderChoicesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Friday 1 January 2027, 21:00 UTC.
    private let friday = Date(timeIntervalSince1970: 1_798_837_200)

    func testTheFrequencyIsReadFromTheStoredPeriod() {
        XCTAssertEqual(CustomReminderFrequency(repeating: false, period: 86_400), .once)
        XCTAssertEqual(CustomReminderFrequency(repeating: true, period: 86_400), .daily)
        XCTAssertEqual(CustomReminderFrequency(repeating: true, period: 259_200), .everyThreeDays)
        XCTAssertEqual(CustomReminderFrequency(repeating: true, period: 604_800), .weekly)
        XCTAssertEqual(CustomReminderFrequency(repeating: true, period: 14_400), .own)
        for choice in CustomReminderFrequency.allCases {
            guard let period = choice.period else { continue }
            XCTAssertEqual(CustomReminderFrequency(repeating: true, period: period), choice)
        }
    }

    func testEveryStoredAlertIsKeptByItsOwnStyle() {
        for chimeOnly in [false, true] {
            for silent in [false, true] {
                var reminder = CustomReminder.make(title: "Needle", period: 86_400, now: friday)
                reminder.chimeOnly = chimeOnly
                reminder.silent = silent
                let before = reminder
                CustomReminderAlertStyle(reminder).apply(to: &reminder)
                XCTAssertEqual(reminder, before)
            }
        }
    }

    func testTheDaysAreKeptAndBothOffCountsAsEveryDay() {
        var reminder = CustomReminder.make(title: "Needle", period: 86_400, now: friday)
        for days in CustomReminderDays.allCases {
            days.apply(to: &reminder)
            XCTAssertEqual(CustomReminderDays(reminder), days)
        }
        reminder.weekdays = false
        reminder.weekends = false
        XCTAssertEqual(CustomReminderDays(reminder), .every)
    }

    func testTheNextDatesSkipTheWeekend() {
        var reminder = CustomReminder.make(title: "Needle", period: 86_400, now: friday)
        reminder.nextDue = friday
        XCTAssertEqual(reminder.upcoming(2, calendar: calendar), [friday.addingTimeInterval(86_400), friday.addingTimeInterval(2 * 86_400)])
        reminder.weekends = false
        XCTAssertEqual(reminder.upcoming(2, calendar: calendar), [friday.addingTimeInterval(3 * 86_400), friday.addingTimeInterval(4 * 86_400)])
        reminder.repeating = false
        XCTAssertEqual(reminder.upcoming(2, calendar: calendar), [])
    }

    func testTheOtherTitleIsNamedOnlyWhenTwoTakeTurns() {
        var reminder = CustomReminder.make(title: "Left arm", period: 86_400, now: friday)
        XCTAssertNil(CustomReminderFormat.nextTitle(reminder))
        reminder.alternating = true
        XCTAssertNil(CustomReminderFormat.nextTitle(reminder))
        reminder.alternateTitle = "Right arm"
        XCTAssertEqual(CustomReminderFormat.nextTitle(reminder), "Right arm")
        reminder.alternate = true
        XCTAssertEqual(CustomReminderFormat.nextTitle(reminder), "Left arm")
    }

    func testThePictureFollowsTheWords() {
        XCTAssertEqual(CustomReminderFormat.symbol(for: "Замінити голку"), "syringe.fill")
        XCTAssertEqual(CustomReminderFormat.symbol(for: "Замовити сенсори"), "cart.fill")
        XCTAssertEqual(CustomReminderFormat.symbol(for: "Call the doctor"), "bell.fill")
    }

    func testTheLastNightEndsAtTheLastSendTime() throws {
        let settings = MorningSummarySettings(enabled: true, nightStartMinutes: 23 * 60, sendMinutes: 7 * 60)
        let evening = try XCTUnwrap(MorningSummaryPlanner.lastNight(before: friday, settings: settings, calendar: calendar))
        XCTAssertEqual(evening.send, friday.addingTimeInterval(-14 * 3600))
        XCTAssertEqual(evening.start, friday.addingTimeInterval(-22 * 3600))
        // during the next night it is still the night before
        let atNight = try XCTUnwrap(MorningSummaryPlanner.lastNight(before: friday.addingTimeInterval(5 * 3600), settings: settings, calendar: calendar))
        XCTAssertEqual(atNight, evening)
    }
}
