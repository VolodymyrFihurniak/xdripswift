//
//  SensorSiteLogTests.swift
//  xdripTests
//
//  Sensor wear-site log (SensorSiteLog.swift): one entry per sensor start date, replaced on a new choice, newest
//  first, limited to the newest 30, text of "Other" trimmed and cut, an unreadable value reads as an empty log.
//

import XCTest
@testable import xdrip

final class SensorSiteLogTests: XCTestCase {
    /// 2026-12-08 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    private func makeStore() throws -> (SensorSiteLogStore, UserDefaults) {
        let name = "SensorSiteLogTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (SensorSiteLogStore(defaults: defaults), defaults)
    }

    private func start(daysAgo: Int) -> Date {
        now.addingTimeInterval(-TimeInterval(daysAgo) * 86_400)
    }

    func testChoiceIsKeptPerSensorStart() throws {
        let (store, _) = try makeStore()
        store.set(.upperArm, other: nil, forSensorStart: start(daysAgo: 3), now: now)
        XCTAssertEqual(store.entry(forSensorStart: start(daysAgo: 3))?.site, .upperArm)
        XCTAssertNil(store.entry(forSensorStart: start(daysAgo: 4)))
        XCTAssertEqual(store.entry(forSensorStart: start(daysAgo: 3))?.recorded, 1_796_731_200)
    }

    func testStartDateKeyIgnoresFractionsOfASecond() throws {
        let (store, _) = try makeStore()
        let exact = start(daysAgo: 1)
        store.set(.thigh, other: nil, forSensorStart: exact, now: now)
        XCTAssertEqual(store.entry(forSensorStart: exact.addingTimeInterval(0.3))?.site, .thigh)
    }

    func testANewChoiceReplacesTheOldOne() throws {
        let (store, _) = try makeStore()
        store.set(.thigh, other: nil, forSensorStart: start(daysAgo: 2), now: now)
        store.set(.abdomen, other: nil, forSensorStart: start(daysAgo: 2), now: now)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.site, .abdomen)
    }

    func testClearRemovesOnlyThatSensor() throws {
        let (store, _) = try makeStore()
        store.set(.thigh, other: nil, forSensorStart: start(daysAgo: 2), now: now)
        store.set(.buttocks, other: nil, forSensorStart: start(daysAgo: 12), now: now)
        store.clear(forSensorStart: start(daysAgo: 2))
        XCTAssertNil(store.entry(forSensorStart: start(daysAgo: 2)))
        XCTAssertEqual(store.entry(forSensorStart: start(daysAgo: 12))?.site, .buttocks)
    }

    func testEntriesAreNewestSensorFirstAndRecentSkipsTheCurrent() throws {
        let (store, _) = try makeStore()
        store.set(.buttocks, other: nil, forSensorStart: start(daysAgo: 24), now: now)
        store.set(.upperArm, other: nil, forSensorStart: start(daysAgo: 2), now: now)
        store.set(.thigh, other: nil, forSensorStart: start(daysAgo: 12), now: now)
        XCTAssertEqual(store.entries.map(\.site), [.upperArm, .thigh, .buttocks])

        let earlier = store.recent(limit: 10, excluding: start(daysAgo: 2))
        XCTAssertEqual(earlier.map(\.site), [.thigh, .buttocks])
        XCTAssertEqual(store.recent(limit: 1, excluding: start(daysAgo: 2)).map(\.site), [.thigh])
    }

    func testOnlyTheNewestThirtySensorsAreKept() throws {
        let (store, _) = try makeStore()
        for day in 0 ..< 35 {
            store.set(.upperArm, other: nil, forSensorStart: start(daysAgo: day), now: now)
        }
        XCTAssertEqual(store.entries.count, 30)
        XCTAssertNotNil(store.entry(forSensorStart: start(daysAgo: 29)))
        XCTAssertNil(store.entry(forSensorStart: start(daysAgo: 30)))
    }

    func testOtherTextIsTrimmedCutAndShownAsTheSummary() throws {
        let (store, _) = try makeStore()
        let entry = store.set(.other, other: "  left shoulder blade  ", forSensorStart: start(daysAgo: 1), now: now)
        XCTAssertEqual(entry.otherText, "left shoulder blade")
        XCTAssertEqual(entry.summary, "left shoulder blade")

        let long = String(repeating: "x", count: 100)
        XCTAssertEqual(store.set(.other, other: long, forSensorStart: start(daysAgo: 1), now: now).otherText?.count, 60)

        // No words: the summary falls back to the name of the site.
        let empty = store.set(.other, other: "   ", forSensorStart: start(daysAgo: 1), now: now)
        XCTAssertNil(empty.otherText)
        XCTAssertEqual(empty.summary, SensorSite.other.title)
    }

    func testTextIsDroppedWhenTheSiteIsNotOther() throws {
        let (store, _) = try makeStore()
        let entry = store.set(.thigh, other: "something", forSensorStart: start(daysAgo: 1), now: now)
        XCTAssertNil(entry.otherText)
        XCTAssertEqual(entry.summary, SensorSite.thigh.title)
    }

    func testUnreadableValueReadsAsAnEmptyLog() throws {
        let (store, defaults) = try makeStore()
        defaults.set(Data([0x01, 0x02, 0x03]), forKey: SensorSiteLogStore.defaultsKey)
        XCTAssertEqual(store.entries, [])
        store.set(.lowerBack, other: nil, forSensorStart: start(daysAgo: 1), now: now)
        XCTAssertEqual(store.entries.count, 1)
    }

    func testStoredEntriesSurviveANewStoreOnTheSameDefaults() throws {
        let (store, defaults) = try makeStore()
        store.set(.lowerBack, other: nil, forSensorStart: start(daysAgo: 1), now: now)
        let reopened = SensorSiteLogStore(defaults: defaults)
        XCTAssertEqual(reopened.entry(forSensorStart: start(daysAgo: 1))?.site, .lowerBack)
    }

    func testTheSideIsKeptAndLeftOutForOther() throws {
        let (store, _) = try makeStore()
        let arm = store.set(.upperArm, side: .left, other: nil, forSensorStart: start(daysAgo: 3), now: now)
        XCTAssertEqual(store.entry(forSensorStart: start(daysAgo: 3))?.side, .left)
        XCTAssertEqual(arm.summary, SensorSite.upperArm.title + ", " + SensorSide.left.title)
        XCTAssertNil(store.set(.other, side: .right, other: "calf", forSensorStart: start(daysAgo: 1), now: now).side)
    }

    /// Entries stored before the app asked for the side.
    func testAnEntryWithoutASideStillReads() throws {
        let (store, defaults) = try makeStore()
        defaults.set(Data(#"[{"sensorStart":1796472000,"site":"thigh","recorded":1796472060}]"#.utf8), forKey: SensorSiteLogStore.defaultsKey)
        XCTAssertEqual(store.entries, [SensorSiteEntry(sensorStart: 1_796_472_000, site: .thigh, otherText: nil, recorded: 1_796_472_060, side: nil)])
        XCTAssertEqual(store.entries.first?.summary, SensorSite.thigh.title)
    }

    func testTheSchemeMirrorsThePersonFromTheFront() {
        XCTAssertEqual(SensorSiteSpot.side(atViewersLeft: true, isFront: true), .right)
        XCTAssertEqual(SensorSiteSpot.side(atViewersLeft: false, isFront: true), .left)
        XCTAssertEqual(SensorSiteSpot.side(atViewersLeft: true, isFront: false), .left)
        XCTAssertEqual(SensorSiteSpot.side(atViewersLeft: false, isFront: false), .right)
    }
}

/// Sensor history (bottom of SensorSiteLog.swift). Durations and accuracy numbers from `tools/sensor_history_reference.py`,
/// a Python port of `SensorHistoryBuilder`.
final class SensorHistoryTests: XCTestCase {
    /// 2026-12-08 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    private func at(_ daysAgo: Double) -> Date {
        now.addingTimeInterval(-daysAgo * 86_400)
    }

    private func sensor(_ id: String, start: Double, end: Double? = nil, lastReading: Double? = nil) -> SensorHistorySensor {
        SensorHistorySensor(id: id, startDate: at(start), endDate: end.map { at($0) }, lastReadingDate: lastReading.map { at($0) })
    }

    private func pair(_ daysAgo: Double, meter: Double, shown: Double) -> SensorHistoryPair {
        SensorHistoryPair(checkDate: at(daysAgo), readingDate: at(daysAgo).addingTimeInterval(600),
                          referenceMgDl: meter, readingMgDl: shown)
    }

    private func build(_ sensors: [SensorHistorySensor], live: [String: [SensorHistoryPair]] = [:], oldest: Double?,
                       records: [String: SensorHistoryRecord] = [:], labels: [String: SensorAccuracyLabel] = [:])
        -> (items: [SensorHistoryItem], records: [String: SensorHistoryRecord]) {
        SensorHistoryBuilder.build(sensors: sensors, livePairs: live, oldestReadingDate: oldest.map { at($0) },
                                   records: records, labels: labels, calibratedSensorIDs: [], now: now)
    }

    func testDurationsActiveSensorAndAStartByMistake() {
        let fifteenMinutes = 15.0 / 1_440
        let built = build([
            sensor("stopped", start: 20, end: 5, lastReading: 6),
            sensor("orphan", start: 60),
            sensor("active", start: 3, lastReading: 0.001),
            sensor("mistake", start: 40, end: 40 - fifteenMinutes)
        ], oldest: 20)

        XCTAssertEqual(built.items.map { $0.id }, ["active", "stopped", "orphan"])
        XCTAssertEqual(built.items.map { $0.isActive }, [true, false, false])
        // The stopped sensor worked until its last reading, the orphan until the next sensor was started.
        XCTAssertEqual(built.items.map { $0.workedFor }, [3 * 86_400, 14 * 86_400, 20 * 86_400])
        XCTAssertNil(built.items.first?.accuracy)
    }

    func testStopIsTheEndWhenNoReadingsAreStored() {
        XCTAssertEqual(SensorHistoryBuilder.endOfUse(startDate: at(20), endDate: at(5), lastReading: nil, newerStart: at(4)), at(5))
        XCTAssertEqual(SensorHistoryBuilder.endOfUse(startDate: at(20), endDate: at(5), lastReading: at(4), newerStart: nil), at(5))
        XCTAssertEqual(SensorHistoryBuilder.endOfUse(startDate: at(20), endDate: nil, lastReading: nil, newerStart: nil), at(20))
    }

    func testCleanedUpChecksAreKeptAndDeletedOnesAreNot() throws {
        let record = SensorHistoryRecord(lastReadingDate: at(26.5), pairs: [
            pair(38, meter: 100, shown: 112),
            pair(35, meter: 200, shown: 181),
            // After the oldest stored reading and no longer a check: the person deleted it.
            pair(28, meter: 100, shown: 100)
        ])
        let built = build([sensor("old", start: 40, end: 26, lastReading: 26.5)],
                          live: ["old": [pair(27, meter: 150, shown: 165)]], oldest: 30, records: ["old": record])

        let item = try XCTUnwrap(built.items.first)
        let accuracy = try XCTUnwrap(item.accuracy)
        XCTAssertEqual(item.workedFor, 13.5 * 86_400)
        XCTAssertTrue(item.includesRemovedChecks)
        XCTAssertEqual(accuracy.count, 3)
        XCTAssertEqual(accuracy.mardPercent, 10.5, accuracy: 1e-9)
        XCTAssertEqual(accuracy.meanAbsoluteDifferenceMgDl, 15.333333333333334, accuracy: 1e-9)
        XCTAssertEqual(accuracy.meanDifferenceMgDl, 2.6666666666666665, accuracy: 1e-9)
        XCTAssertEqual(accuracy.within15Percent, 100, accuracy: 1e-9)
        XCTAssertEqual(built.records["old"]?.pairs.count, 3)
    }

    func testAStoredCheckReplacesTheKeptOne() throws {
        let record = SensorHistoryRecord(lastReadingDate: nil, pairs: [pair(38, meter: 100, shown: 112)])
        let built = build([sensor("old", start: 40, end: 26)], live: ["old": [pair(38, meter: 100, shown: 130)]],
                          oldest: nil, records: ["old": record])

        let item = try XCTUnwrap(built.items.first)
        XCTAssertFalse(item.includesRemovedChecks)
        XCTAssertEqual(item.accuracy?.count, 1)
        XCTAssertEqual(try XCTUnwrap(item.accuracy).mardPercent, 30, accuracy: 1e-9)
    }

    func testLastReadingSurvivesTheCleanup() {
        let record = SensorHistoryRecord(lastReadingDate: at(30), pairs: [])
        let built = build([sensor("old", start: 44, end: 28)], oldest: 10, records: ["old": record])
        XCTAssertEqual(built.items.first?.lastReadingDate, at(30))
        XCTAssertEqual(built.items.first?.workedFor, 14 * 86_400)
        XCTAssertEqual(built.records["old"], record)
    }

    func testCalibrationModeIsNamedOnlyForACalibratedSensor() {
        let label = SensorAccuracyLabel(source: "Sibionics 2", glucoseModelRaw: Sibionics2GlucoseModel.stock.rawValue,
                                        calibrationModeRaw: Sibionics2CalibrationMode.jugglucoNG.rawValue)
        XCTAssertEqual(SensorHistoryBuilder.algorithmTitles(label: label, calibrated: false), [Sibionics2GlucoseModel.stock.title])
        XCTAssertEqual(SensorHistoryBuilder.algorithmTitles(label: label, calibrated: true),
                       [Sibionics2GlucoseModel.stock.title, Sibionics2CalibrationMode.jugglucoNG.title])
        XCTAssertEqual(SensorHistoryBuilder.algorithmTitles(label: nil, calibrated: true), [])
    }

    func testRecordsAreWrittenAndReadBack() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SensorHistoryTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(SensorHistoryStore(url: url).records, [:])

        let records = ["a": SensorHistoryRecord(lastReadingDate: at(2), pairs: [pair(3, meter: 100, shown: 112)])]
        let returned = SensorHistoryStore(url: url).update { _ in (7, records) }

        XCTAssertEqual(returned, 7)
        XCTAssertEqual(SensorHistoryStore(url: url).records, records)
    }

    func testDurationUsesTheTwoLargestUnits() {
        let day = Texts_Common.dayshort
        let hour = Texts_Common.hourshort
        let minute = Texts_Common.minuteshort
        XCTAssertEqual(SensorHistoryFormatting.duration(14 * 86_400 + 5 * 3_600 + 59), "14\(day) 5\(hour)")
        XCTAssertEqual(SensorHistoryFormatting.duration(5 * 3_600 + 20 * 60), "5\(hour) 20\(minute)")
        XCTAssertEqual(SensorHistoryFormatting.duration(40 * 60), "40\(minute)")
        XCTAssertEqual(SensorHistoryFormatting.duration(-60), "0\(minute)")
    }

    func testTheTermComesFromAnySensorOfTheType() {
        let items = build([
            sensor("active", start: 3, lastReading: 0.001),
            sensor("full", start: 20, end: 5, lastReading: 6.5),
            sensor("early", start: 40, end: 26, lastReading: 27.5),
            sensor("unknown", start: 60, end: 50, lastReading: 50)
        ], oldest: 70, labels: [
            "active": SensorAccuracyLabel(source: "Sibionics 2", lifeDays: 14),
            "full": SensorAccuracyLabel(source: "Sibionics 2"),
            "early": SensorAccuracyLabel(source: "Sibionics 2"),
            "unknown": SensorAccuracyLabel(source: "Libre 2 EU")
        ]).items

        XCTAssertEqual(items.map(\.life), [14 * 86_400, 14 * 86_400, 14 * 86_400, nil])
        // 13.5 of 14 days is a full term, 12.5 is not, and a sensor in use has not ended yet.
        XCTAssertEqual(items.map(\.workedItsTerm), [nil, true, false, nil])

        let types = SensorHistoryTotals.bySource(items)
        XCTAssertEqual(types.map(\.source), ["Sibionics 2", "Libre 2 EU"])
        XCTAssertEqual(types.map(\.totals.count), [3, 1])
        XCTAssertEqual(types.first?.totals.averageDuration, 13 * 86_400)
    }

    func testASiteAddsUpItsSensorsByTheNumberOfChecks() throws {
        let items = build([
            sensor("first", start: 40, end: 26, lastReading: 26.5),
            sensor("second", start: 20, end: 5, lastReading: 6)
        ], live: [
            "first": [pair(38, meter: 100, shown: 112)],
            "second": [pair(18, meter: 100, shown: 112), pair(15, meter: 200, shown: 181), pair(7, meter: 150, shown: 165)]
        ], oldest: 50).items
        func entry(_ daysAgo: Double, _ site: SensorSite) -> SensorSiteEntry {
            SensorSiteEntry(sensorStart: SensorSiteLogStore.key(for: at(daysAgo)), site: site, otherText: nil, recorded: 0, side: nil)
        }
        let summaries = SensorSiteSummary.make(entries: [entry(40, .upperArm), entry(20, .upperArm), entry(60, .abdomen)], items: items)

        XCTAssertEqual(summaries.map(\.site), [.upperArm, .abdomen])
        XCTAssertEqual(summaries.map(\.count), [2, 1])
        XCTAssertEqual(summaries.first?.averageDuration, 13.75 * 86_400)
        // 12 % once and 12, 9.5 and 10 % on the other sensor.
        XCTAssertEqual(try XCTUnwrap(summaries.first?.mardPercent), 10.875, accuracy: 1e-9)
        // The sensor of this site is no longer stored.
        XCTAssertNil(summaries.last?.averageDuration)
        XCTAssertNil(summaries.last?.mardPercent)
    }
}
