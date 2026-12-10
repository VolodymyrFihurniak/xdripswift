//
//  GlucoMenTests.swift
//  xdripTests
//
//  The block parsers (records, index, serial, read request) are checked against the unchanged xDrip+
//  `RecordBlock`, `IndexBlock`, `SerialBlock` and `T5StRead` run on the JVM: `tools/glucomen_reference/`
//  copies them from a clone of NightscoutFoundation/xDrip, takes out only the lombok annotations and
//  prints the vectors below. The mg/dL values use the fork's factor 18.0182 (xDrip+ uses 18.01559) with
//  xDrip+'s BigDecimal rounding. The walk and the reader are the fork's logic around those parsers and
//  are tested against a simulated meter. Never compared with a real GlucoMen.
//

import XCTest
@testable import xdrip

private func bytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).map { offset in
        let start = hex.index(hex.startIndex, offsetBy: offset)
        return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
    }
}

private struct RecordVector {
    let label: String
    /// The eight data bytes of the record (the response's flag byte left out).
    let data: String
    let mgdl: Bool
    let control: Bool
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let mmol: Double
    let check: Int
    let computed: Int
    let okay: Bool
    let usable: Bool
    let usableKetone: Bool
    /// Seconds since 1970 for a clock in UTC, from xDrip+'s `Calendar`.
    let timestamp: Double
}

private struct IndexVector {
    let data: String
    let glucose: Int
    let ketone: Int
    let memoryState: Int
    let glucoseFull: Bool
    let ketoneFull: Bool
}

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

// MARK: - Protocol

final class GlucoMenProtocolTests: XCTestCase {

    private let recordVectors: [RecordVector] = [
        RecordVector(label: "good", data: "19C028A5123437C5", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 197, computed: 197, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "good-low-nibble-flags", data: "19C528A5123437CA", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 202, computed: 202, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "good-zero-unknown", data: "1820FDEE00006588", mgdl: false, control: false, year: 2024, month: 2, day: 29, hour: 23, minute: 59, mmol: 10.1, check: 136, computed: 136, okay: true, usable: true, usableKetone: true, timestamp: 1709251140),
        RecordVector(label: "good-max-mmol", data: "1A701F00FFFFFF9D", mgdl: false, control: false, year: 2026, month: 7, day: 31, hour: 0, minute: 0, mmol: 25.5, check: 157, computed: 157, okay: true, usable: true, usableKetone: true, timestamp: 1785456000),
        RecordVector(label: "control", data: "59C028A512343705", mgdl: false, control: true, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 5, computed: 5, okay: true, usable: false, usableKetone: false, timestamp: 1765186860),
        RecordVector(label: "mgdl", data: "99C028A512343745", mgdl: true, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 69, computed: 69, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "bad-check", data: "19C028A512343700", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 0, computed: 197, okay: false, usable: false, usableKetone: false, timestamp: 1765186860),
        RecordVector(label: "month-0", data: "190028A512343705", mgdl: false, control: false, year: 2025, month: 0, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 5, computed: 5, okay: false, usable: false, usableKetone: false, timestamp: 1733650860),
        RecordVector(label: "month-13", data: "19D028A5123437D5", mgdl: false, control: false, year: 2025, month: 13, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 213, computed: 213, okay: false, usable: false, usableKetone: false, timestamp: 1767865260),
        RecordVector(label: "day-0", data: "19C020A5123437BD", mgdl: false, control: false, year: 2025, month: 12, day: 0, hour: 9, minute: 41, mmol: 5.5, check: 189, computed: 189, okay: false, usable: false, usableKetone: false, timestamp: 1764495660),
        RecordVector(label: "hour-24", data: "19C008A7123437A7", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 24, minute: 41, mmol: 5.5, check: 167, computed: 167, okay: false, usable: false, usableKetone: false, timestamp: 1765240860),
        RecordVector(label: "min-60", data: "19C028F112343711", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 60, mmol: 5.5, check: 17, computed: 17, okay: false, usable: false, usableKetone: false, timestamp: 1765188000),
        RecordVector(label: "mmol-0", data: "19C028A51234008E", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 0.0, check: 142, computed: 142, okay: false, usable: false, usableKetone: false, timestamp: 1765186860),
        RecordVector(label: "mmol-0.9", data: "19C028A512340997", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 0.9, check: 151, computed: 151, okay: true, usable: false, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "mmol-1.0", data: "19C028A512340A98", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 1.0, check: 152, computed: 152, okay: true, usable: false, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "mmol-1.1", data: "19C028A512340B99", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 1.1, check: 153, computed: 153, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "year-2021", data: "15C028A5123437C1", mgdl: false, control: false, year: 2021, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 193, computed: 193, okay: true, usable: false, usableKetone: false, timestamp: 1638956460),
        RecordVector(label: "year-2022", data: "161028A512343712", mgdl: false, control: false, year: 2022, month: 1, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 18, computed: 18, okay: true, usable: true, usableKetone: true, timestamp: 1641634860),
        RecordVector(label: "unknown-d4-weighted", data: "19C028A5010037E7", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 231, computed: 231, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "unknown-d4-high", data: "19C028A5C80037AD", mgdl: false, control: false, year: 2025, month: 12, day: 8, hour: 9, minute: 41, mmol: 5.5, check: 173, computed: 173, okay: true, usable: true, usableKetone: true, timestamp: 1765186860),
        RecordVector(label: "ketone-2.4", data: "19B05E1600001855", mgdl: false, control: false, year: 2025, month: 11, day: 30, hour: 18, minute: 5, mmol: 2.4, check: 85, computed: 85, okay: true, usable: true, usableKetone: true, timestamp: 1764525900),
    ]

    private let indexVectors: [IndexVector] = [
        IndexVector(data: "012C0500", glucose: 300, ketone: 5, memoryState: 0, glucoseFull: false, ketoneFull: false),
        IndexVector(data: "00000000", glucose: 0, ketone: 0, memoryState: 0, glucoseFull: false, ketoneFull: false),
        IndexVector(data: "03E8000A", glucose: 1000, ketone: 0, memoryState: 10, glucoseFull: true, ketoneFull: false),
        IndexVector(data: "00C810A0", glucose: 200, ketone: 16, memoryState: 160, glucoseFull: false, ketoneFull: true),
        IndexVector(data: "00C81002", glucose: 200, ketone: 16, memoryState: 2, glucoseFull: true, ketoneFull: false),
        IndexVector(data: "00C81008", glucose: 200, ketone: 16, memoryState: 8, glucoseFull: true, ketoneFull: false),
        IndexVector(data: "00C81020", glucose: 200, ketone: 16, memoryState: 32, glucoseFull: false, ketoneFull: true),
        IndexVector(data: "00C81080", glucose: 200, ketone: 16, memoryState: 128, glucoseFull: false, ketoneFull: true),
        IndexVector(data: "00C81000", glucose: 200, ketone: 16, memoryState: 0, glucoseFull: false, ketoneFull: false),
        IndexVector(data: "FFFFFFFF", glucose: 65535, ketone: 255, memoryState: 255, glucoseFull: true, ketoneFull: true),
    ]

    private let serialVectors: [(data: String, serial: String?)] = [
        ("3534333231434241", "ABC12345"),
        ("0000343332314342", "BC1234"),
        ("4142434400000000", nil),
        ("4142000000000000", nil),
        ("0000000000000000", nil),
        ("3132333435363738", "87654321"),
        ("01020304", nil),
    ]

    private let readVectors: [(block: Int, count: Int, frame: String)] = [
        (6, 2, "023306000100"),
        (8, 1, "023308000000"),
        (209, 2, "0233D1000100"),
        (211, 2, "0233D3000100"),
        (9, 2, "023309000100"),
        (107, 2, "02336B000100"),
        (2207, 2, "02339F080100"),
        (4660, 5, "023334120400"),
        (0, 0, "023300000000"),
        (65535, 65536, "0233FFFFFFFF"),
    ]

    private let mgDlVectors: [(valueByte: Int, mgDl: Double)] = [
        (0, 0.0),
        (9, 16.22),
        (10, 18.02),
        (11, 19.82),
        (24, 43.24),
        (55, 99.1),
        (101, 181.98),
        (255, 459.46),
    ]

    func testRecordsMatchTheXdripPlusParser() throws {
        for vector in recordVectors {
            let record = try XCTUnwrap(GlucoMenRecord.parse(bytes(vector.data)), vector.label)
            XCTAssertEqual(record.mgdl, vector.mgdl, vector.label)
            XCTAssertEqual(record.control, vector.control, vector.label)
            XCTAssertEqual(record.year, vector.year, vector.label)
            XCTAssertEqual(record.month, vector.month, vector.label)
            XCTAssertEqual(record.day, vector.day, vector.label)
            XCTAssertEqual(record.hour, vector.hour, vector.label)
            XCTAssertEqual(record.minute, vector.minute, vector.label)
            XCTAssertEqual(record.mmol, vector.mmol, vector.label)
            XCTAssertEqual(record.checkDigit, vector.check, vector.label)
            XCTAssertEqual(record.computedCheckDigit, vector.computed, vector.label)
            XCTAssertEqual(record.isOkay, vector.okay, vector.label)
            XCTAssertEqual(record.isUsableGlucose, vector.usable, vector.label)
            XCTAssertEqual(record.isUsableKetone, vector.usableKetone, vector.label)
            // xDrip+'s Calendar rolls an impossible date over (month 13, hour 24); only a valid one is compared.
            if vector.okay {
                XCTAssertEqual(record.date(calendar: utc)?.timeIntervalSince1970, vector.timestamp, vector.label)
            }
        }
    }

    func testRecordsOfTheWrongSizeAreRefused() {
        XCTAssertNil(GlucoMenRecord.parse([]))
        XCTAssertNil(GlucoMenRecord.parse(bytes("19C028A5123437")))
        XCTAssertNil(GlucoMenRecord.parse(bytes("19C028A5123437C500")))
    }

    func testIndexMatchesTheXdripPlusParser() throws {
        for vector in indexVectors {
            let index = try XCTUnwrap(GlucoMenIndex.parse(bytes(vector.data)), vector.data)
            XCTAssertEqual(index.glucoseRecords, vector.glucose, vector.data)
            XCTAssertEqual(index.ketoneRecords, vector.ketone, vector.data)
            XCTAssertEqual(index.memoryState, vector.memoryState, vector.data)
            XCTAssertEqual(index.glucoseMemoryFull, vector.glucoseFull, vector.data)
            XCTAssertEqual(index.ketoneMemoryFull, vector.ketoneFull, vector.data)
        }
        XCTAssertNil(GlucoMenIndex.parse(bytes("012C05")))
    }

    func testSerialMatchesTheXdripPlusParser() {
        for vector in serialVectors {
            XCTAssertEqual(GlucoMenSerial.parse(bytes(vector.data)), vector.serial, vector.data)
        }
    }

    func testReadRequestMatchesTheXdripPlusEncoder() {
        for vector in readVectors {
            XCTAssertEqual(GlucoMenCommand.readRequest(block: vector.block, count: vector.count), bytes(vector.frame),
                           "block \(vector.block) count \(vector.count)")
        }
    }

    func testMgDlUsesTheForkFactorAndXdripPlusRounding() throws {
        for vector in mgDlVectors {
            // Record bytes for a value byte, check digit worked out from the layout in the doc comment.
            let body: [UInt8] = [0x19, 0xC0, 0x28, 0xA5, 0x12, 0x34, UInt8(vector.valueByte)]
            var sum = 0
            for (position, value) in body.enumerated() { sum += Int(value) * (position == 4 ? 10 : 1) }
            let record = try XCTUnwrap(GlucoMenRecord.parse(body + [UInt8(sum & 0xFF)]))
            XCTAssertEqual(record.mgDl, vector.mgDl, "value byte \(vector.valueByte)")
        }
    }

    func testDeviceIdentification() {
        // Least significant byte first, as Android's Tag.getId() and CoreNFC's identifier give it.
        XCTAssertEqual(GlucoMenDevice.identify(uid: bytes("112233445526" + "02E0")), .aero2K)
        // The opposite order is accepted too.
        XCTAssertEqual(GlucoMenDevice.identify(uid: bytes("E00226" + "5544332211")), .aero2K)
        // Another product code, another manufacturer, another prefix, a wrong length.
        XCTAssertNil(GlucoMenDevice.identify(uid: bytes("112233445524" + "02E0")))
        XCTAssertNil(GlucoMenDevice.identify(uid: bytes("112233445526" + "07E0")))
        XCTAssertNil(GlucoMenDevice.identify(uid: bytes("112233445526" + "0201")))
        XCTAssertNil(GlucoMenDevice.identify(uid: bytes("3344556626" + "02E0")))
        XCTAssertNil(GlucoMenDevice.identify(uid: []))
    }

    func testMemoryMap() {
        // xDrip+ Aero2kDevice / BaseDevice, in blocks.
        XCTAssertEqual(GlucoMenDevice.serialBlock, 6)
        XCTAssertEqual(GlucoMenDevice.indexBlock, 8)
        XCTAssertEqual(GlucoMenDevice.aero2K.glucoseRecordBlock(0), 209)
        XCTAssertEqual(GlucoMenDevice.aero2K.glucoseRecordBlock(999), 2207)
        XCTAssertEqual(GlucoMenDevice.aero2K.ketoneRecordBlock(0), 9)
        XCTAssertEqual(GlucoMenDevice.aero2K.ketoneRecordBlock(49), 107)
        // 200 blocks between the ketone and the glucose area, two blocks a record.
        XCTAssertEqual(GlucoMenDevice.maxKetoneRecords, 100)
    }
}

// MARK: - Test meter

private struct SimulatedFailure: Error {}

/// A GlucoMen memory: blocks of four bytes at the Aero 2K addresses.
private final class SimulatedGlucoMen: GlucoMenBlockSource {
    var blocks: [Int: [UInt8]] = [:]
    private(set) var requests: [[Int]] = []
    /// Block number to the number of reads of it that fail first; `Int.max` fails for good.
    var failures: [Int: Int] = [:]

    init(serial: String = "ABC12345", glucose: [[UInt8]], ketones: [[UInt8]] = [], memoryState: UInt8 = 0) {
        let device = GlucoMenDevice.aero2K
        put(Array(serial.utf8.reversed()), at: GlucoMenDevice.serialBlock)
        let count = glucose.count
        put([UInt8(count >> 8), UInt8(count & 0xFF), UInt8(ketones.count), memoryState], at: GlucoMenDevice.indexBlock)
        for (index, record) in glucose.enumerated() { put(record, at: device.glucoseRecordBlock(index)) }
        for (index, record) in ketones.enumerated() { put(record, at: device.ketoneRecordBlock(index)) }
    }

    private func put(_ data: [UInt8], at block: Int) {
        for offset in 0..<(data.count / 4) { blocks[block + offset] = Array(data[offset * 4..<offset * 4 + 4]) }
    }

    func readBlocks(first block: Int, count: Int) async throws -> [UInt8] {
        requests.append([block, count])
        if let left = failures[block], left > 0 {
            if left != Int.max { failures[block] = left - 1 }
            throw SimulatedFailure()
        }
        var result: [UInt8] = []
        for number in block..<(block + count) {
            guard let data = blocks[number] else { throw SimulatedFailure() }
            result += data
        }
        return result
    }
}

/// A record laid out as the doc comment of `GlucoMenRecord` says, with its check digit.
private func recordBytes(_ date: Date, tenths: Int, mgdl: Bool = false, control: Bool = false, badCheck: Bool = false) -> [UInt8] {
    let parts = utc.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let d0 = (mgdl ? 0x80 : 0) | (control ? 0x40 : 0) | ((parts.year! - 2000) & 0x3F)
    let d1 = parts.month! << 4
    let word = parts.day! | (parts.hour! << 5) | (parts.minute! << 10)
    let body: [Int] = [d0, d1, word & 0xFF, word >> 8, 0x12, 0x34, tenths]
    var sum = 0
    for (position, value) in body.enumerated() { sum += value * (position == 4 ? 10 : 1) }
    let check = (sum + (badCheck ? 1 : 0)) & 0xFF
    return (body + [check]).map { UInt8($0) }
}

/// 2025-12-08 10:41:00 UTC, on a minute so the records, which carry no seconds, keep exact ages.
private let now = Date(timeIntervalSince1970: 1_765_190_460)

private func minutesAgo(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

private func makeReader(ketones: Bool = true, existing: GlucoMenExisting = GlucoMenExisting()) -> GlucoMenReader {
    var reader = GlucoMenReader(device: .aero2K)
    reader.includeKetones = ketones
    reader.existing = existing
    reader.calendar = utc
    reader.retryDelay = 0
    reader.now = { now }
    return reader
}

// MARK: - Walk

final class GlucoMenWalkTests: XCTestCase {

    private func record(_ date: Date, tenths: Int = 55, mgdl: Bool = false, control: Bool = false, badCheck: Bool = false) throws -> GlucoMenRecord {
        try XCTUnwrap(GlucoMenRecord.parse(recordBytes(date, tenths: tenths, mgdl: mgdl, control: control, badCheck: badCheck)))
    }

    private func makeWalk(_ kind: GlucoMenWalk.Kind, full: Bool = false, existing: GlucoMenExisting = GlucoMenExisting()) -> GlucoMenWalk {
        GlucoMenWalk(kind: kind, memoryFull: full, now: now, existing: existing, calendar: utc)
    }

    func testNewResultsAreCollectedNewestFirstAndReadingGoesOn() throws {
        var walk = makeWalk(.glucose)
        XCTAssertTrue(walk.offer(try record(minutesAgo(5), tenths: 55)))
        XCTAssertTrue(walk.offer(try record(minutesAgo(65), tenths: 101)))
        XCTAssertEqual(walk.fresh.map(\.mgDl), [99.1, 181.98])
        XCTAssertEqual(walk.fresh.map(\.date), [minutesAgo(5), minutesAgo(65)])
        XCTAssertEqual(walk.fresh.map(\.mmol), [5.5, 10.1])
    }

    func testReadingStopsAtTheFirstKnownResultUnlessTheMemoryIsFull() throws {
        let known = GlucoMenExisting(glucose: [.init(date: minutesAgo(5).addingTimeInterval(20), mgDl: 99.5)])
        var stopping = makeWalk(.glucose, existing: known)
        XCTAssertFalse(stopping.offer(try record(minutesAgo(5), tenths: 55)))
        XCTAssertTrue(stopping.fresh.isEmpty)
        var wrapping = makeWalk(.glucose, full: true, existing: known)
        XCTAssertTrue(wrapping.offer(try record(minutesAgo(5), tenths: 55)))
        XCTAssertTrue(wrapping.fresh.isEmpty)
        // A different value at the same time is another measurement.
        var other = makeWalk(.glucose, existing: known)
        XCTAssertTrue(other.offer(try record(minutesAgo(5), tenths: 80)))
        XCTAssertEqual(other.fresh.count, 1)
    }

    func testTheSameResultTwiceInOneScanIsKeptOnce() throws {
        var walk = makeWalk(.glucose, full: true)
        XCTAssertTrue(walk.offer(try record(minutesAgo(10), tenths: 55)))
        XCTAssertTrue(walk.offer(try record(minutesAgo(10), tenths: 55)))
        XCTAssertEqual(walk.fresh.count, 1)
    }

    func testReadingStopsAtAResultOlderThanAMonthUnlessTheMemoryIsFull() throws {
        var stopping = makeWalk(.glucose)
        XCTAssertTrue(stopping.offer(try record(daysAgo(29.9))))
        XCTAssertFalse(stopping.offer(try record(daysAgo(30.1))))
        XCTAssertEqual(stopping.fresh.count, 1)
        var wrapping = makeWalk(.glucose, full: true)
        XCTAssertTrue(wrapping.offer(try record(daysAgo(30.1))))
        XCTAssertTrue(wrapping.fresh.isEmpty)
    }

    func testUnusableResultsAreSkippedAndReadingGoesOn() throws {
        var walk = makeWalk(.glucose)
        XCTAssertTrue(walk.offer(try record(minutesAgo(5), control: true)))
        XCTAssertTrue(walk.offer(try record(minutesAgo(6), badCheck: true)))
        XCTAssertTrue(walk.offer(try record(minutesAgo(7), tenths: 10)))
        XCTAssertTrue(walk.offer(try record(minutesAgo(8), tenths: 0)))
        XCTAssertTrue(walk.fresh.isEmpty)
        XCTAssertEqual(walk.unsupportedUnits, 0)
    }

    func testResultsInMgDlAreCountedNotRead() throws {
        var walk = makeWalk(.glucose)
        XCTAssertTrue(walk.offer(try record(minutesAgo(5), mgdl: true)))
        XCTAssertTrue(walk.fresh.isEmpty)
        XCTAssertEqual(walk.unsupportedUnits, 1)
    }

    func testAGlucoseResultFromTheNearFutureIsMovedToNowAndAFarOneIsSkipped() throws {
        var walk = makeWalk(.glucose)
        XCTAssertTrue(walk.offer(try record(now.addingTimeInterval(5 * 60))))
        XCTAssertEqual(walk.fresh.map(\.date), [now])
        // More than ten minutes ahead is a wrong clock: skipped, and reading goes on for the older ones.
        XCTAssertTrue(walk.offer(try record(now.addingTimeInterval(11 * 60), tenths: 80)))
        XCTAssertEqual(walk.fresh.count, 1)
        XCTAssertEqual(walk.skippedFuture, 1)
    }

    func testKetoneResultsBecomeNotesAndAKnownNoteStopsTheWalk() throws {
        var walk = makeWalk(.ketone)
        XCTAssertTrue(walk.offer(try record(minutesAgo(30), tenths: 24)))
        XCTAssertEqual(walk.fresh.map(\.ketoneNote), ["Ketone 2.4 mmol/L"])
        let known = GlucoMenExisting(notes: [.init(date: minutesAgo(30).addingTimeInterval(-15), text: "Ketone 2.4 mmol/L")])
        var stopping = makeWalk(.ketone, existing: known)
        XCTAssertFalse(stopping.offer(try record(minutesAgo(30), tenths: 24)))
        // A note with other text at the same time does not count.
        let other = GlucoMenExisting(notes: [.init(date: minutesAgo(30), text: "Ketone 3.1 mmol/L")])
        var going = makeWalk(.ketone, existing: other)
        XCTAssertTrue(going.offer(try record(minutesAgo(30), tenths: 24)))
        XCTAssertEqual(going.fresh.count, 1)
    }

    func testKetoneRulesDifferFromGlucoseAtOneAndTheFuture() throws {
        // A ketone value of 0.5 mmol/L is a result (glucose needs more than 1.0).
        var walk = makeWalk(.ketone)
        XCTAssertTrue(walk.offer(try record(minutesAgo(30), tenths: 5)))
        XCTAssertEqual(walk.fresh.count, 1)
        // A ketone result after now is skipped, even by a minute (a glucose one is moved to now).
        XCTAssertTrue(walk.offer(try record(now.addingTimeInterval(60), tenths: 24)))
        XCTAssertEqual(walk.fresh.count, 1)
        XCTAssertEqual(walk.skippedFuture, 1)
    }
}

// MARK: - Reader

final class GlucoMenReaderTests: XCTestCase {

    private func newMeter(memoryState: UInt8 = 0) -> SimulatedGlucoMen {
        // Oldest first: record 4 is the newest.
        SimulatedGlucoMen(glucose: [recordBytes(daysAgo(32), tenths: 60), recordBytes(daysAgo(31), tenths: 70),
                                    recordBytes(minutesAgo(125), tenths: 11), recordBytes(minutesAgo(65), tenths: 101),
                                    recordBytes(minutesAgo(5), tenths: 55)],
                          ketones: [recordBytes(minutesAgo(600), tenths: 12), recordBytes(minutesAgo(30), tenths: 24)],
                          memoryState: memoryState)
    }

    func testFirstScanReadsNewestFirstAndStopsAtTheMonthBoundary() async throws {
        let meter = newMeter()
        let readout = try await makeReader().run(source: meter).get()
        XCTAssertEqual(readout.serial, "ABC12345")
        XCTAssertEqual(readout.index, GlucoMenIndex(glucoseRecords: 5, ketoneRecords: 2, memoryState: 0))
        XCTAssertEqual(readout.glucose.map(\.mgDl), [99.1, 181.98, 19.82])
        XCTAssertEqual(readout.glucose.map(\.date), [minutesAgo(5), minutesAgo(65), minutesAgo(125)])
        XCTAssertEqual(readout.ketones.map(\.ketoneNote), ["Ketone 2.4 mmol/L", "Ketone 1.2 mmol/L"])
        XCTAssertTrue(readout.complete)
        // Serial, index, glucose records 4, 3, 2 and 1 (the first one older than a month), ketone records 1 and 0.
        XCTAssertEqual(meter.requests, [[6, 2], [8, 1], [217, 2], [215, 2], [213, 2], [211, 2], [11, 2], [9, 2]])
        XCTAssertEqual(readout.recordsRead, 6)
    }

    func testAFullMemoryIsReadToTheEnd() async throws {
        let meter = newMeter(memoryState: 0x02)
        let readout = try await makeReader(ketones: false).run(source: meter).get()
        XCTAssertEqual(readout.glucose.count, 3)
        XCTAssertEqual(meter.requests.map { $0[0] }, [6, 8, 217, 215, 213, 211, 209])
        XCTAssertTrue(readout.complete)
    }

    func testASecondScanStopsAtTheNewestKnownResult() async throws {
        let meter = newMeter()
        let known = GlucoMenExisting(glucose: [.init(date: minutesAgo(65), mgDl: 181.98), .init(date: minutesAgo(5), mgDl: 99.1)],
                                     notes: [.init(date: minutesAgo(30), text: "Ketone 2.4 mmol/L")])
        let readout = try await makeReader(existing: known).run(source: meter).get()
        XCTAssertTrue(readout.glucose.isEmpty)
        XCTAssertTrue(readout.ketones.isEmpty)
        XCTAssertEqual(meter.requests, [[6, 2], [8, 1], [217, 2], [11, 2]])
        XCTAssertTrue(readout.complete)
    }

    func testKetonesCanBeLeftOut() async throws {
        let meter = newMeter()
        let readout = try await makeReader(ketones: false).run(source: meter).get()
        XCTAssertTrue(readout.ketones.isEmpty)
        XCTAssertFalse(meter.requests.contains([11, 2]))
    }

    func testUnusableAndMgDlRecordsDoNotStopTheRead() async throws {
        let meter = SimulatedGlucoMen(glucose: [recordBytes(minutesAgo(40), tenths: 80),
                                                recordBytes(minutesAgo(30), tenths: 90, control: true),
                                                recordBytes(minutesAgo(20), tenths: 90, mgdl: true),
                                                recordBytes(minutesAgo(10), tenths: 90, badCheck: true)])
        let readout = try await makeReader().run(source: meter).get()
        XCTAssertEqual(readout.glucose.map(\.mmol), [8.0])
        XCTAssertEqual(readout.unsupportedUnits, 1)
        XCTAssertEqual(readout.recordsRead, 4)
    }

    func testAnUnreadableSerialOrIndexIsAProblem() async {
        let noSerial = SimulatedGlucoMen(glucose: [])
        noSerial.blocks[6] = nil
        let serialResult = await makeReader().run(source: noSerial)
        XCTAssertEqual(serialResult, .failure(.serial))

        let noIndex = SimulatedGlucoMen(glucose: [])
        noIndex.blocks[8] = nil
        let indexResult = await makeReader().run(source: noIndex)
        XCTAssertEqual(indexResult, .failure(.index))

        // Four letters, then padding, are not a serial number.
        let shortSerial = SimulatedGlucoMen(glucose: [])
        shortSerial.blocks[6] = [0x00, 0x00, 0x00, 0x00]
        shortSerial.blocks[7] = [0x32, 0x31, 0x42, 0x41]
        let shortResult = await makeReader().run(source: shortSerial)
        XCTAssertEqual(shortResult, .failure(.serial))
    }

    func testAReadThatFailsKeepsWhatCameBeforeIt() async throws {
        let meter = newMeter()
        meter.failures[213] = Int.max // glucose record 2
        let readout = try await makeReader().run(source: meter).get()
        XCTAssertFalse(readout.complete)
        XCTAssertEqual(readout.glucose.map(\.mgDl), [99.1, 181.98])
        XCTAssertTrue(readout.ketones.isEmpty)
        // Three tries at the failing block, then the scan ends without the ketones.
        XCTAssertEqual(meter.requests.filter { $0[0] == 213 }.count, 3)
        XCTAssertFalse(meter.requests.contains([11, 2]))
    }

    func testADroppedReadIsTriedAgain() async throws {
        let meter = newMeter()
        meter.failures[215] = 1
        let readout = try await makeReader().run(source: meter).get()
        XCTAssertTrue(readout.complete)
        XCTAssertEqual(readout.glucose.count, 3)
        XCTAssertEqual(meter.requests.filter { $0[0] == 215 }.count, 2)
    }

    func testTheTimeBudgetEndsTheScanWithWhatWasRead() async throws {
        let meter = newMeter()
        var reader = makeReader()
        var ticks = 0
        // Each look at the clock is 20 seconds later; the budget is 50.
        reader.now = {
            defer { ticks += 1 }
            return now.addingTimeInterval(Double(ticks) * 20)
        }
        let readout = try await reader.run(source: meter).get()
        XCTAssertFalse(readout.complete)
        XCTAssertEqual(readout.recordsRead, 2)
        XCTAssertEqual(meter.requests, [[6, 2], [8, 1], [217, 2], [215, 2]])
    }

    func testMoreKetoneRecordsThanFitBeforeTheGlucoseAreNotReadAsKetones() async throws {
        let device = GlucoMenDevice.aero2K
        let meter = SimulatedGlucoMen(glucose: [], ketones: [])
        meter.blocks[8] = [0, 0, 200, 0]
        for index in 0..<100 { meter.blocks[device.ketoneRecordBlock(index)] = [0, 0, 0, 0]; meter.blocks[device.ketoneRecordBlock(index) + 1] = [0, 0, 0, 0] }
        let readout = try await makeReader().run(source: meter).get()
        XCTAssertEqual(readout.recordsRead, 100)
        XCTAssertTrue(readout.complete)
        XCTAssertFalse(meter.requests.contains { $0[0] >= 209 })
    }
}

// MARK: - Store, import and text

final class GlucoMenImportTests: XCTestCase {

    private func freshDefaults() -> UserDefaults {
        let name = "GlucoMenTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testStoreKeepsMetersAndTheKetoneChoice() {
        let defaults = freshDefaults()
        XCTAssertTrue(GlucoMenStore.meters(defaults: defaults).isEmpty)
        XCTAssertTrue(GlucoMenStore.readsKetones(defaults: defaults))
        GlucoMenStore.setReadsKetones(false, defaults: defaults)
        XCTAssertFalse(GlucoMenStore.readsKetones(defaults: defaults))

        GlucoMenStore.recordScan(serial: "AAA11111", glucose: 3, ketones: 1, at: now.addingTimeInterval(-3600), defaults: defaults)
        GlucoMenStore.recordScan(serial: "BBB22222", glucose: 5, ketones: 0, at: now.addingTimeInterval(-60), defaults: defaults)
        GlucoMenStore.recordScan(serial: "AAA11111", glucose: 2, ketones: 4, at: now, defaults: defaults)
        let meters = GlucoMenStore.meters(defaults: defaults)
        XCTAssertEqual(meters.map(\.serial), ["AAA11111", "BBB22222"])
        XCTAssertEqual(meters.first?.glucoseImported, 5)
        XCTAssertEqual(meters.first?.ketonesImported, 5)
        GlucoMenStore.remove(serial: "AAA11111", defaults: defaults)
        XCTAssertEqual(GlucoMenStore.meters(defaults: defaults).map(\.serial), ["BBB22222"])
    }

    @MainActor
    func testSavedResultsAreBgChecksAndNotesAndAScanAgainFindsNothingNew() async throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let defaults = freshDefaults()
        let meter = SimulatedGlucoMen(glucose: [recordBytes(minutesAgo(65), tenths: 101), recordBytes(minutesAgo(5), tenths: 55)],
                                      ketones: [recordBytes(minutesAgo(30), tenths: 24)])
        let first = try await makeReader().run(source: meter).get()
        XCTAssertEqual(first.glucose.count, 2)

        let added = GlucoMenImport.save(first, coreDataManager: core, defaults: defaults)
        XCTAssertEqual(added.glucose, 2)
        XCTAssertEqual(added.ketones, 1)
        XCTAssertTrue(defaults.nightscoutSyncRequired)

        let treatments = TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(limit: nil, fromDate: nil)
        let checks = treatments.filter { $0.treatmentType == .BgCheck }.sorted { $0.date < $1.date }
        XCTAssertEqual(checks.map(\.value), [181.98, 99.1])
        XCTAssertEqual(checks.map(\.date), [minutesAgo(65), minutesAgo(5)])
        XCTAssertEqual(Set(checks.compactMap(\.enteredBy)), ["GlucoMen ABC12345"])
        let notes = treatments.filter { $0.treatmentType == .Note }
        XCTAssertEqual(notes.map(\.notes), ["Ketone 2.4 mmol/L"])
        XCTAssertEqual(notes.map(\.nightscoutEventType), [ConstantsNightscout.noteEventType])
        XCTAssertEqual(notes.map(\.date), [minutesAgo(30)])
        XCTAssertEqual(notes.first?.enteredBy, "GlucoMen ABC12345")

        // The same meter again: what was saved is found, so the walk stops at the newest result.
        let existing = GlucoMenImport.existing(coreDataManager: core, now: now)
        XCTAssertEqual(existing.glucose.count, 2)
        XCTAssertEqual(existing.notes.map(\.text), ["Ketone 2.4 mmol/L"])
        let again = try await makeReader(existing: existing).run(source: meter).get()
        XCTAssertTrue(again.glucose.isEmpty)
        XCTAssertTrue(again.ketones.isEmpty)
        XCTAssertEqual(GlucoMenImport.save(again, coreDataManager: core, defaults: defaults).glucose, 0)
    }

    func testSummaryTellsWhatWasAddedAndWhatWasLeftOut() {
        let index = GlucoMenIndex(glucoseRecords: 1, ketoneRecords: 0, memoryState: 0)
        func readout(unsupported: Int = 0, complete: Bool = true) -> GlucoMenReadout {
            GlucoMenReadout(serial: "ABC12345", index: index, glucose: [], ketones: [], unsupportedUnits: unsupported,
                            skippedFuture: 0, recordsRead: 1, complete: complete)
        }
        XCTAssertEqual(GlucoMenSettingsView.summary(readout: readout(), added: (0, 0)),
                       ExperimentalTexts.text("glucoMen.nothingNew", "Nothing new on this meter."))
        XCTAssertEqual(GlucoMenSettingsView.summary(readout: readout(), added: (3, 1)),
                       String(format: ExperimentalTexts.text("glucoMen.addedGlucose", "%d readings added as BG checks."), 3) + " "
                       + String(format: ExperimentalTexts.text("glucoMen.addedKetones", "%d ketone results added as notes."), 1))
        XCTAssertEqual(GlucoMenSettingsView.summary(readout: readout(unsupported: 2, complete: false), added: (1, 0)),
                       String(format: ExperimentalTexts.text("glucoMen.addedGlucose", "%d readings added as BG checks."), 1) + " "
                       + ExperimentalTexts.text("glucoMen.mgdl", "Results shown in mg/dL are not supported yet and were skipped.") + " "
                       + ExperimentalTexts.text("glucoMen.partial", "The read was cut short: older results may be missing. Scan again to get them."))
    }
}
