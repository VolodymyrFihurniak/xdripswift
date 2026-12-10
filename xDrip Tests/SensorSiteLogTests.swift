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
}
