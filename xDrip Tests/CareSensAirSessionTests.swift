//
//  CareSensAirSessionTests.swift
//  xdripTests
//
//  The session logic (cursor, gaps, duplicates, legacy batch clock, journal replay) is JugglucoNG's
//  `CareSensAirSession`; the cases are those of its JVM test `CareSensAirSessionTests`, run against a stand-in
//  engine whose answer depends on how many records it has seen, so a replay that skipped or repeated a record
//  would show. The journal file format is the fork's own (not JugglucoNG's). Never run on a real sensor.
//

import XCTest
@testable import xdrip

/// Answers `100 + the number of records processed so far`, so two engines agree only when they saw the same records.
private final class CountingEngine: CareSensAirEngine {
    var processed = 0
    var fail = false

    func process(sequence: Int, timestampSeconds: Int64, samples: [Int], temperatureCelsius: Double) throws -> CareSensAirOutput {
        if fail { throw NSError(domain: "calculation", code: 1) }
        processed += 1
        return CareSensAirOutput(sequence: sequence, timestampSeconds: timestampSeconds, glucoseMgdl: 100 + Double(processed), rate: 0,
                                 error: 0, stage: 1, historySequences: [], historyMgdl: [], exact: true, usable: true)
    }
}

final class CareSensAirSessionTests: XCTestCase {

    private typealias Support = CareSensAirTestSupport
    private let start: Int64 = 1_709_726_400
    private lazy var now: Int64 = start + 3_600
    private var directories = [URL]()

    override func tearDown() {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        directories.removeAll()
        super.tearDown()
    }

    private func newDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("caresens-air-test-" + UUID().uuidString)
        directories.append(url)
        return url
    }

    private func config() -> CareSensAirJournal.Config {
        var packed = [UInt8](repeating: 0, count: CareSensAirFactoryConfig.packedBytes)
        Support.put32(&packed, CareSensAirFactoryConfig.startOffset, start)
        return CareSensAirJournal.Config(packed: packed, startSeconds: start)
    }

    private func record(_ sequence: Int, timestamp: Int64? = nil, deviceError: Int = 0) -> [UInt8] {
        return Support.record(sequence: sequence, timestamp: timestamp ?? start + Int64(sequence) * 300, deviceError: deviceError)
    }

    /// A session on `journal` with a fresh engine, as after a restart.
    private func reopened(_ journal: CareSensAirJournal) throws -> CareSensAirSession {
        return CareSensAirSession(journal: journal, config: try XCTUnwrap(try journal.loadConfig()), engine: CountingEngine())
    }

    private func accepted(_ arrival: CareSensAirSession.Arrival, file: StaticString = #filePath, line: UInt = #line) throws -> CareSensAirSession.Computed {
        guard case .accepted(let computed) = arrival, let value = computed else {
            XCTFail("expected an accepted reading", file: file, line: line)
            throw NSError(domain: "test", code: 1)
        }
        return value
    }

    private func newSession() throws -> (CareSensAirJournal, CareSensAirSession, URL) {
        let directory = newDirectory()
        let journal = CareSensAirJournal(directory: directory)
        let config = config()
        try journal.saveConfig(config)
        return (journal, CareSensAirSession(journal: journal, config: config, engine: CountingEngine()), directory)
    }

    func testRestartReplaysTheSameFilterAndAFailedAheadRequestDoesNotMoveTheCursor() throws {
        let (journal, first, _) = try newSession()
        XCTAssertEqual(try first.receive(frame: record(2), now: now), .gap)
        XCTAssertEqual(first.cursor, 0)
        let one = try accepted(try first.receive(frame: record(1), now: now))
        XCTAssertEqual(try first.receive(frame: record(1), now: now), .duplicate)
        let two = try accepted(try first.receive(frame: record(2), now: now))
        XCTAssertEqual(first.cursor, 2)
        XCTAssertEqual(try reopened(journal).recover(), [one, two])
        let three = try accepted(try first.receive(frame: record(3), now: now))
        XCTAssertEqual(try reopened(journal).recover(), [one, two, three])
    }

    func testANativeDeviceErrorIsJournaledWithoutCallingTheAlgorithm() throws {
        let (journal, session, _) = try newSession()
        guard case .accepted(let computed) = try session.receive(frame: record(1, deviceError: -2), now: now) else { return XCTFail("expected accepted") }
        XCTAssertNil(computed)
        XCTAssertEqual(session.cursor, 1)
        let next = try accepted(try session.receive(frame: record(2), now: now))
        XCTAssertEqual(next.output.glucoseMgdl, 101)
        XCTAssertEqual(try reopened(journal).recover(), [next])
    }

    func testPassesTheLegacyBatchClockAndKeepsActualTransmitterTimes() throws {
        let (journal, session, _) = try newSession()
        let reading = try accepted(try session.receive(frame: record(1, timestamp: 0), now: now, batchCount: 3, batchIndex: 1))
        XCTAssertFalse(reading.hasSensorTime)
        XCTAssertEqual(reading.output.timestampSeconds, now - 600)
        let farFuture = try accepted(try session.receive(frame: record(2, timestamp: now + 7200), now: now))
        XCTAssertTrue(farFuture.hasSensorTime)
        XCTAssertEqual(farFuture.output.timestampSeconds, now + 7200)
        XCTAssertEqual(try reopened(journal).recover(), [reading, farFuture])
    }

    func testALateStartAndASubsequentGapSurviveReplayWithTheirOriginalSequenceNumbers() throws {
        let (journal, session, _) = try newSession()
        XCTAssertEqual(try session.receive(frame: record(7), now: now), .gap)
        let seven = try accepted(try session.receive(frame: record(7), now: now, allowGap: true))
        XCTAssertEqual(try session.receive(frame: record(9), now: now), .gap)
        let nine = try accepted(try session.receive(frame: record(9), now: now, allowGap: true))
        XCTAssertEqual(try session.receive(frame: record(8), now: now), .duplicate)
        let restored = try reopened(journal)
        XCTAssertEqual(try restored.recover(), [seven, nine])
        XCTAssertEqual(restored.cursor, 9)
        XCTAssertEqual(restored.firstMissingRange, 1...6)
    }

    func testFramesThatAreNotRecordsOrAreOutsideTheSequenceRangeAreInvalid() throws {
        let (_, session, _) = try newSession()
        XCTAssertEqual(try session.receive(frame: Array(record(1).prefix(83)), now: now), .invalid)
        XCTAssertEqual(try session.receive(frame: record(0), now: now), .invalid)
        XCTAssertEqual(try session.receive(frame: record(4609), now: now, allowGap: true), .invalid)
        XCTAssertEqual(session.cursor, 0)
    }

    func testAFailedCalculationDoesNotAppendTheRecord() throws {
        let directory = newDirectory()
        let journal = CareSensAirJournal(directory: directory)
        let config = config()
        try journal.saveConfig(config)
        let engine = CountingEngine()
        engine.fail = true
        let broken = CareSensAirSession(journal: journal, config: config, engine: engine)
        XCTAssertThrowsError(try broken.receive(frame: record(1), now: now)) { error in
            XCTAssertTrue(error is CareSensAirSession.CalculationFailure)
        }
        let recovered = try reopened(journal)
        XCTAssertEqual(try recovered.recover().count, 0)
        XCTAssertEqual(try accepted(try recovered.receive(frame: record(1), now: now)).output.glucoseMgdl, 101)
    }

    func testTornAndBadChecksumTailsAreRetriedButInteriorCorruptionFailsClosed() throws {
        let (journal, session, directory) = try newSession()
        let first = try accepted(try session.receive(frame: record(1), now: now))
        let records = directory.appendingPathComponent(CareSensAirJournal.recordsFileName)

        // a torn tail: part of an entry that never finished
        let handle = try FileHandle(forWritingTo: records)
        handle.seekToEndOfFile()
        handle.write(Data(count: 50))
        handle.closeFile()
        let restored = try reopened(journal)
        XCTAssertEqual(try restored.recover(), [first])
        XCTAssertEqual(restored.cursor, 1)
        _ = try accepted(try restored.receive(frame: record(2), now: now))

        // a bad checksum in the last entry is the same torn write
        var bytes = try Data(contentsOf: records)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: records)
        let retried = try reopened(journal)
        XCTAssertEqual(try retried.recover(), [first])
        _ = try accepted(try retried.receive(frame: record(2), now: now))

        // a bad byte inside an entry that is followed by another one cannot be a torn write
        bytes = try Data(contentsOf: records)
        bytes[CareSensAirJournal.headerBytes + 24] ^= 0x0C
        try bytes.write(to: records)
        XCTAssertThrowsError(try reopened(journal).recover()) { error in
            XCTAssertTrue(error is CareSensAirJournal.CorruptJournal)
        }
    }

    func testTheConfigurationRoundTripsAndABadOneIsCorruption() throws {
        let directory = newDirectory()
        let journal = CareSensAirJournal(directory: directory)
        XCTAssertNil(try journal.loadConfig())
        let saved = config()
        try journal.saveConfig(saved)
        XCTAssertEqual(try journal.loadConfig(), saved)

        let file = directory.appendingPathComponent(CareSensAirJournal.configFileName)
        var bytes = try Data(contentsOf: file)
        bytes[10] ^= 1
        try bytes.write(to: file)
        XCTAssertThrowsError(try journal.loadConfig()) { error in
            XCTAssertTrue(error is CareSensAirJournal.CorruptJournal)
        }
        try Data(bytes.prefix(100)).write(to: file)
        XCTAssertThrowsError(try journal.loadConfig())
    }

    func testClearingTheJournalForgetsTheSession() throws {
        let (journal, session, directory) = try newSession()
        _ = try accepted(try session.receive(frame: record(1), now: now))
        journal.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertNil(try journal.loadConfig())
    }
}
