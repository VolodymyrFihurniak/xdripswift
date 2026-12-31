//
//  OttaiSessionTests.swift
//  xdrip tests
//
//  Tests of `OttaiSession.swift`. The vectors in `OttaiSessionVectors` are the output of the unchanged
//  JugglucoNG Kotlin helpers and a harness holding verbatim copies of its session functions, run on the
//  JVM; the structural tests at the end (history chain, least recently used map, payload bytes) check
//  this fork's own code against values computed by hand and cross-checked in Python.
//

import XCTest
@testable import xdrip

final class OttaiSessionTests: XCTestCase {

    // MARK: vector helpers

    private func rows(_ tag: String) -> [[String]] {
        return OttaiSessionVectors.timing
            .map { $0.components(separatedBy: "|") }
            .filter { $0.first == tag }
            .map { Array($0.dropFirst()) }
    }

    private func bool(_ text: String) -> Bool { return text == "true" }

    // MARK: timing helpers

    func testFreshLiveSample() {
        for row in rows("FRESH") {
            XCTAssertEqual(OttaiTiming.isFreshLiveSample(receivedAtMs: Int64(row[0])!, sampleMs: Int64(row[1])!), bool(row[2]), row.joined(separator: "|"))
        }
    }

    func testArrivalBoundAndAnchoredTimes() {
        for row in rows("ARRIVALSTART") {
            XCTAssertEqual(OttaiTiming.arrivalBoundStartMs(dataNo: Int(row[0])!, receivedAtMs: Int64(row[1])!), Int64(row[2])!, row.joined(separator: "|"))
        }
        for row in rows("ANCHORED") {
            XCTAssertEqual(OttaiTiming.anchoredLiveSampleMs(startMs: Int64(row[0])!, dataNo: Int(row[1])!, receivedAtMs: Int64(row[2])!), Int64(row[3])!, row.joined(separator: "|"))
        }
    }

    func testUsableLiveMonitorTime() {
        for row in rows("MONITOR") {
            XCTAssertEqual(OttaiTiming.isUsableLiveMonitorTime(monitorMs: Int64(row[0])!, receivedAtMs: Int64(row[1])!), bool(row[2]), row.joined(separator: "|"))
        }
    }

    func testReadLiveAfterHistory() {
        for row in rows("READLIVE") {
            XCTAssertEqual(OttaiTiming.shouldReadLiveAfterHistory(receivedAtMs: Int64(row[0])!, lastLiveFrameAtMs: Int64(row[1])!), bool(row[2]), row.joined(separator: "|"))
        }
    }

    func testAdjacentSample() {
        for row in rows("ADJ") {
            XCTAssertEqual(
                OttaiTiming.isAdjacentSample(previousDataNo: Int(row[0])!, previousSampleMs: Int64(row[1])!, dataNo: Int(row[2])!, sampleMs: Int64(row[3])!),
                bool(row[4]), row.joined(separator: "|")
            )
        }
    }

    func testPersistedCounterAheadOfLive() {
        for row in rows("AHEAD") {
            XCTAssertEqual(OttaiTiming.isPersistedDataNoAheadOfLive(previousDataNo: Int(row[0])!, liveDataNo: Int(row[1])!), bool(row[2]), row.joined(separator: "|"))
            XCTAssertEqual(OttaiTiming.previousDataNoForHistory(previousDataNo: Int(row[0])!, liveDataNo: Int(row[1])!), Int(row[3])!, row.joined(separator: "|"))
        }
    }

    func testHistoryRetriesAfterFrame() {
        for row in rows("RETRIES") {
            XCTAssertEqual(OttaiTiming.historyRetriesAfterFrame(retries: Int(row[0])!, frameMaxDataNo: Int(row[1])!, chunkBestDataNo: Int(row[2])!), Int(row[3])!, row.joined(separator: "|"))
        }
    }

    func testLiveGapRange() {
        for row in rows("GAP") {
            let ceiling = Int(row[2])! == Int(Int32.max) ? Int.max : Int(row[2])!
            let range = OttaiTiming.liveGapRange(previousDataNo: Int(row[0])!, liveDataNo: Int(row[1])!, ceiling: ceiling)
            let text = range.map { "\($0.start)-\($0.endExclusive)" } ?? "NULL"
            XCTAssertEqual(text, row[3], row.joined(separator: "|"))
        }
    }

    func testDataNoCeiling() {
        for row in rows("CEIL") {
            let value = OttaiTiming.dataNoCeilingFor(authoritativeStartMs: Int64(row[0])!, nowMs: Int64(row[1])!, lastDataNo: Int(row[2])!, live: bool(row[3]))
            let expected = Int(row[4])! == Int(Int32.max) ? Int.max : Int(row[4])!
            XCTAssertEqual(value, expected, row.joined(separator: "|"))
        }
        for row in rows("DISTRUST") {
            XCTAssertEqual(OttaiTiming.shouldDistrustCeiling(consecutiveFullDrops: Int(row[0])!), bool(row[1]), row.joined(separator: "|"))
        }
    }

    func testBackfillPercent() {
        for row in rows("PERCENT") {
            XCTAssertEqual(OttaiHistoryChain.historyBackfillPercent(chainStart: Int(row[0])!, nextStart: Int(row[1])!, endExclusive: Int(row[2])!), Int(row[3])!, row.joined(separator: "|"))
        }
    }

    func testNotifyHoldsPollDown() {
        func reading(valid: Bool, raw: Int) -> OttaiReading {
            let record = OttaiRecord(dataNo: 1, voltage: 0, runtimeSec: 60, rawCurrent: raw, temperatureC: 30, recordBytes: [UInt8](repeating: 0, count: 12))
            return OttaiReading(record: record, adjustGlucose: 5, monitorTimeMs: 0, valid: valid, formulaFailed: false)
        }
        let expected = Dictionary(uniqueKeysWithValues: rows("POLLDOWN").map { ($0[0], bool($0[1])) })
        XCTAssertEqual(OttaiTiming.notifyHoldsPollDown([]), expected["empty"])
        XCTAssertEqual(OttaiTiming.notifyHoldsPollDown([reading(valid: true, raw: 10)]), expected["valid"])
        XCTAssertEqual(OttaiTiming.notifyHoldsPollDown([reading(valid: true, raw: 0)]), expected["zero"])
        XCTAssertEqual(OttaiTiming.notifyHoldsPollDown([reading(valid: false, raw: 10)]), expected["invalid"])
        XCTAssertEqual(OttaiTiming.notifyHoldsPollDown([reading(valid: false, raw: 10), reading(valid: true, raw: 10)]), expected["last"])
    }

    // MARK: arrival start correction

    func testArrivalStartCorrectionSequences() {
        var correctors: [String: OttaiArrivalStartCorrection] = [:]
        for row in rows("COR") {
            let name = row[0]
            var corrector = correctors[name] ?? OttaiArrivalStartCorrection()
            let label = row.joined(separator: "|")
            if row[2] == "seed" {
                corrector.onAnchorSeeded(startMs: Int64(row[3])!, seedArrivalStartMs: Int64(row[4])!)
                XCTAssertEqual(corrector.floorMs(), Int64(row[5])!, label)
            } else {
                let result = corrector.onAcceptedLive(anchorStartMs: Int64(row[3])!, dataNo: Int(row[4])!, receivedAtMs: Int64(row[5])!)
                XCTAssertEqual(result, Int64(row[6])!, label)
                XCTAssertEqual(corrector.floorMs(), Int64(row[7])!, label)
            }
            correctors[name] = corrector
        }
    }

    // MARK: pipeline scenarios

    private func parseReading(_ text: String) -> OttaiReading {
        let f = text.components(separatedBy: ":")
        let record = OttaiRecord(
            dataNo: Int(f[0])!, voltage: 0, runtimeSec: Int(f[4])!, rawCurrent: Int(f[2])!,
            temperatureC: Double(bitPattern: UInt64(f[3], radix: 16)!), recordBytes: [UInt8](repeating: 0, count: 12)
        )
        return OttaiReading(
            record: record, adjustGlucose: Double(bitPattern: UInt64(f[1], radix: 16)!),
            monitorTimeMs: Int64(f[5])!, valid: f[6] == "1", formulaFailed: false
        )
    }

    private func hex32(_ value: Float) -> String {
        return String(format: "%08x", value.bitPattern)
    }

    private func stateText(_ p: OttaiPipeline) -> String {
        let parts: [String] = [
            String(p.lastDataNo), String(p.streamStartMs), p.streamStartReliable ? "1" : "0", String(p.activeTimeMs),
            String(p.persisted.lastAcceptedDataNo), String(p.persisted.lastAcceptedSampleMs), hex32(p.persisted.lastAcceptedMmol),
            String(p.persisted.lastAcceptedRawCurrent), String(p.consecutiveContinuityRejects), String(p.lastEvaluatedDataNo),
            String(p.lastEvaluatedSampleMs), String(p.consecutiveCeilingFullDrops), p.ceilingDistrusted ? "1" : "0",
            p.streamNotifyPhaseKnown ? "1" : "0", String(p.lastLiveFrameAtMs),
        ]
        return parts.joined(separator: ",")
    }

    func testPipelineScenariosMatchTheKotlinHarness() {
        var pipelines: [String: OttaiPipeline] = [:]
        for scenario in OttaiSessionVectors.scenarios {
            let f = scenario.components(separatedBy: "|")
            pipelines[f[0]] = OttaiPipeline(activeTimeMs: Int64(f[1])!)
        }
        XCTAssertEqual(pipelines.count, 9)
        var checked = 0
        for step in OttaiSessionVectors.steps {
            let f = step.components(separatedBy: "|")
            // name|step|live|notify|recv|now|blank|readings|emitted|mis|drop|arrived|settled|state|trace
            let name = f[0]
            let label = "\(name) step \(f[1])"
            guard var pipeline = pipelines[name] else { return XCTFail("unknown scenario \(name)") }
            let readings = f[7].isEmpty ? [] : f[7].components(separatedBy: ";").map(parseReading)
            let result = pipeline.processFrame(
                readings, live: f[2] == "1", notify: f[3] == "1", receivedAtMs: Int64(f[4])!, nowMs: Int64(f[5])!, methodBlank: f[6] == "1"
            )
            let emitted = result.emitted.map { "\($0.sampleMs):\(hex32($0.mgdl)):\($0.dataNo):\($0.rawCurrent):\($0.fresh ? 1 : 0)" }.joined(separator: ",")
            XCTAssertEqual(emitted, f[8], label + " emitted")
            XCTAssertEqual(result.misframed ? "1" : "0", f[9], label + " misframed")
            XCTAssertEqual(String(result.dropped), f[10], label + " dropped")
            XCTAssertEqual(result.arrived.map(String.init).joined(separator: ","), f[11], label + " arrived")
            XCTAssertEqual(result.settled.map(String.init).joined(separator: ","), f[12], label + " settled")
            XCTAssertEqual(stateText(pipeline), f[13], label + " state")
            XCTAssertEqual(result.trace.joined(separator: ","), f[14], label + " trace")
            pipelines[name] = pipeline
            checked += 1
        }
        XCTAssertEqual(checked, OttaiSessionVectors.steps.count)
    }

    // MARK: least recently used map

    func testLruMapEvictsTheLeastRecentlyUsedEntry() {
        var map = OttaiLruMap<Int>(capacity: 3)
        map.put(1, 10)
        map.put(2, 20)
        map.put(3, 30)
        XCTAssertEqual(map.get(1), 10)      // 1 is now the newest, 2 the oldest
        map.put(4, 40)                       // evicts 2
        XCTAssertNil(map.get(2))
        XCTAssertEqual(map.get(1), 10)
        XCTAssertEqual(map.get(3), 30)
        XCTAssertEqual(map.get(4), 40)
        map.put(3, 31)                       // rewriting a key keeps the size and makes it the newest
        XCTAssertEqual(map.count, 3)
        map.put(5, 50)                       // evicts the oldest, which is now 1
        XCTAssertNil(map.get(1))
        XCTAssertEqual(map.remove(3), 31)
        XCTAssertNil(map.get(3))
        map.removeAll()
        XCTAssertEqual(map.count, 0)
    }

    // MARK: persistence

    func testPersistedPipelineRoundTrips() throws {
        var persisted = OttaiPersistedPipeline()
        persisted.lastDataNo = 4321
        persisted.streamStartMs = 1_759_740_800_000
        persisted.streamStartReliable = true
        persisted.confirmedActiveTimeMs = 1_759_740_000_000
        persisted.lastAcceptedDataNo = 4320
        persisted.lastAcceptedSampleMs = 1_760_000_000_000
        persisted.lastAcceptedMmol = 6.1
        persisted.lastAcceptedRawCurrent = 13000
        let data = try JSONEncoder().encode(persisted)
        XCTAssertEqual(try JSONDecoder().decode(OttaiPersistedPipeline.self, from: data), persisted)
    }

    func testANewSessionKeepsAnchorsAndBaseline() {
        var pipeline = OttaiPipeline(activeTimeMs: 0)
        let record = OttaiRecord(dataNo: 300, voltage: 0, runtimeSec: 18000, rawCurrent: 10000, temperatureC: 32, recordBytes: [UInt8](repeating: 0, count: 12))
        let reading = OttaiReading(record: record, adjustGlucose: 5.0, monitorTimeMs: 0, valid: true, formulaFailed: false)
        let now: Int64 = 1_760_000_000_000
        _ = pipeline.processFrame([reading], live: true, notify: true, receivedAtMs: now, nowMs: now)
        XCTAssertEqual(pipeline.lastDataNo, 300)
        let start = pipeline.streamStartMs
        XCTAssertGreaterThan(start, 0)
        pipeline.beginSession()
        XCTAssertEqual(pipeline.streamStartMs, start)
        XCTAssertEqual(pipeline.lastDataNo, 300)
        XCTAssertEqual(pipeline.persisted.lastAcceptedDataNo, 300)
        XCTAssertEqual(pipeline.lastLiveFrameAtMs, 0)
        XCTAssertEqual(pipeline.consecutiveCeilingFullDrops, 0)
    }

    // MARK: history chain

    func testHistoryRequestPayloadIsStartAndCountLittleEndian() {
        XCTAssertEqual(OttaiHistoryChain.requestPayload(start: 300, count: 270), [44, 1, 14, 1])
        XCTAssertEqual(OttaiHistoryChain.requestPayload(start: 0, count: 1), [0, 0, 1, 0])
        XCTAssertEqual(OttaiHistoryChain.requestPayload(start: 65535, count: 65535), [255, 255, 255, 255])
        XCTAssertEqual(OttaiHistoryChain.requestPayload(start: 1000, count: 5), [232, 3, 5, 0])
    }

    func testHistoryChainCutsARequestIntoChunks() {
        var chain = OttaiHistoryChain()
        XCTAssertTrue(chain.isIdle)
        let first = chain.begin(reason: "post-live", start: 100, count: 600)
        XCTAssertEqual(first?.start, 100)
        XCTAssertEqual(first?.count, 270)
        XCTAssertEqual(chain.pendingNextStart, 370)
        XCTAssertEqual(chain.pendingEndExclusive, 700)
        XCTAssertEqual(chain.chainStart, 100)
        XCTAssertEqual(chain.percentAsked, 45)
        // a chunk is only asked for after the window before it closed
        XCTAssertNil(chain.nextChunk())
        // a frame that reaches the end of the window completes it; one more chunk waits
        let done = chain.frameArrived(arrived: Array(100..<370), settled: Array(100..<370))
        XCTAssertEqual(done, .windowCompleteMoreChunks)
        let second = chain.nextChunk()
        XCTAssertEqual(second?.start, 370)
        XCTAssertEqual(second?.count, 270)
        XCTAssertEqual(chain.pendingNextStart, 640)
        XCTAssertEqual(chain.frameArrived(arrived: Array(370..<640), settled: Array(370..<640)), .windowCompleteMoreChunks)
        let third = chain.nextChunk()
        XCTAssertEqual(third?.start, 640)
        XCTAssertEqual(third?.count, 60)
        XCTAssertNil(chain.pendingReason)
        XCTAssertEqual(chain.chainStart, -1)
        XCTAssertEqual(chain.frameArrived(arrived: Array(640..<700), settled: Array(640..<700)), .chainDone)
        XCTAssertTrue(chain.isIdle)
    }

    func testHistoryChainRejectsInvalidRequests() {
        var chain = OttaiHistoryChain()
        XCTAssertNil(chain.begin(reason: "x", start: -1, count: 10))
        XCTAssertNil(chain.begin(reason: "x", start: 0, count: 0))
        XCTAssertNil(chain.begin(reason: "x", start: 0, count: 0x10000))
        XCTAssertTrue(chain.isIdle)
        let single = chain.begin(reason: "x", start: 7, count: 3)
        XCTAssertEqual(single?.count, 3)
        XCTAssertNil(chain.pendingReason)
        XCTAssertEqual(chain.chainStart, -1)
    }

    func testHistoryChainPartialFramesAndWatchdog() {
        var chain = OttaiHistoryChain()
        _ = chain.begin(reason: "post-live", start: 10, count: 20)
        XCTAssertEqual(chain.frameArrived(arrived: [], settled: []), .ignored)
        XCTAssertEqual(chain.frameArrived(arrived: [10, 11, 12], settled: [10, 11]), .partial)
        XCTAssertEqual(chain.window?.bestDataNo, 12)
        XCTAssertEqual(chain.window?.states[0], OttaiHistoryWindow.settled)
        XCTAssertEqual(chain.window?.states[2], OttaiHistoryWindow.deferred)
        XCTAssertEqual(chain.window?.states[5], OttaiHistoryWindow.missing)
        // the watchdog asks again three times for the same window, then gives it up
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 1))
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 2))
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 3))
        // a frame that goes further than any before refunds the budget
        XCTAssertEqual(chain.frameArrived(arrived: [13, 14], settled: [13, 14]), .partial)
        XCTAssertEqual(chain.window?.retries, 0)
        // a frame that only repeats what was delivered does not
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 1))
        XCTAssertEqual(chain.frameArrived(arrived: [13, 14], settled: [13, 14]), .partial)
        XCTAssertEqual(chain.window?.retries, 1)
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 2))
        XCTAssertEqual(chain.watchdogFired(), .retry(start: 10, count: 20, attempt: 3))
        XCTAssertEqual(chain.watchdogFired(), .giveUp(moreChunks: false))
        XCTAssertTrue(chain.isIdle)
        XCTAssertEqual(chain.watchdogFired(), .nothingInFlight)
    }

    func testHistoryChainGivesUpAWindowAndMovesOn() {
        var chain = OttaiHistoryChain()
        _ = chain.begin(reason: "post-live", start: 0, count: 300)
        XCTAssertTrue(chain.abandonWindow())
        let next = chain.nextChunk()
        XCTAssertEqual(next?.start, 270)
        XCTAssertEqual(next?.count, 30)
        for _ in 0..<OttaiHistoryChain.maxRetries { _ = chain.watchdogFired() }
        XCTAssertEqual(chain.watchdogFired(), .giveUp(moreChunks: false))
        XCTAssertFalse(chain.abandonWindow())
    }

    func testHistoryWindowRejectsEmptyBounds() {
        XCTAssertNil(OttaiHistoryWindow(start: 5, endExclusive: 5))
        XCTAssertNil(OttaiHistoryWindow(start: -1, endExclusive: 5))
        XCTAssertNotNil(OttaiHistoryWindow(start: 0, endExclusive: 1))
        var window = OttaiHistoryWindow(start: 10, endExclusive: 13)!
        window.mark([9, 10, 12, 13], state: OttaiHistoryWindow.settled)
        XCTAssertEqual(window.states, [OttaiHistoryWindow.settled, OttaiHistoryWindow.missing, OttaiHistoryWindow.settled])
        window.mark([10], state: OttaiHistoryWindow.deferred)
        XCTAssertEqual(window.states[0], OttaiHistoryWindow.settled)
        XCTAssertTrue(window.covers(start: 10, endExclusive: 13))
        XCTAssertFalse(window.covers(start: 10, endExclusive: 12))
    }
}

// MARK: - Cold sensors: the record width must be shown (Glucy `OttaiRecordWidthTests`)

/// The driver's payload path as far as the pipeline: decryption, width learning, framing, the formula and the
/// frame's books, as `CGMOttaiTransmitter.handleGlucosePayload` runs it. Expectations are Glucy's.
final class OttaiRecordWidthTests: XCTestCase {

    private static let key = String(repeating: "0", count: 32)
    private static let deviceVersion = "E1.1.4(V1.7.S2530.1)"
    private static let coefficients = "0.1,0.5,18.5,0.0000,-0.0017,0.5010,0.1098,0.015,0.95,0.8,1.1,0.05,172800,1"
        .split(separator: ",").compactMap { Double($0) }
    private static let now: Int64 = 1_760_000_000_000

    private var pipeline = OttaiPipeline()
    private var learned = 0
    private var activeTimeMs: Int64 = 0

    /// A sensor activated `minutes` before now.
    private func useSensor(minutes: Int, learned: Int = 0) {
        activeTimeMs = Self.now - Int64(minutes) * 60_000
        pipeline = OttaiPipeline(activeTimeMs: activeTimeMs)
        self.learned = learned
    }

    @discardableResult
    private func deliver(_ page: [UInt8], live: Bool, notify: Bool = false) throws -> OttaiFrameResult {
        let cipher = try XCTUnwrap(OttaiCrypto.encryptPayload(page, sessionKeyHex: Self.key))
        let payload = try XCTUnwrap(OttaiCrypto.decryptPayload(cipher, sessionKeyHex: Self.key))
        learned = OttaiParser.learnedRecordSize(after: payload, deviceVersion: Self.deviceVersion, current: learned)
        let records = OttaiParser.frameRecords(payload, deviceVersion: Self.deviceVersion, learned: learned > 0 ? learned : nil)
        let method = OttaiMethodDefaults.standard14CoefficientMethod
        let readings = (live ? Array(records.suffix(1)) : records).compactMap {
            OttaiParser.toReading($0, method: method, coefficients: Self.coefficients, activeTimeMs: activeTimeMs)
        }
        return pipeline.processFrame(
            readings, live: live, notify: notify, receivedAtMs: Self.now, nowMs: Self.now,
            cut: OttaiFrameCut(payloadLength: payload.count, records: records)
        )
    }

    private func header(_ front: Int) -> [UInt8] {
        return [0, 0, 0, 0, UInt8(front & 0xFF), UInt8((front >> 8) & 0xFF), 0, 0]
    }

    private func le(_ value: Int) -> [UInt8] {
        return [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    /// 8 byte records: voltage, runtime (3 bytes), current, temperature in hundredths of a degree.
    private func eightBytePage(_ front: Int, raws: [Int], centi: Int) -> [UInt8] {
        var page = header(front)
        for (index, raw) in raws.enumerated() {
            let runtime = (front + index) * 60 + 13
            page += [0x1E, UInt8((runtime >> 16) & 0xFF), UInt8(runtime & 0xFF), UInt8((runtime >> 8) & 0xFF)]
            page += le(raw) + le(centi)
        }
        return page
    }

    private func eightBytePage(_ front: Int, _ count: Int, raw: Int, centi: Int) -> [UInt8] {
        return eightBytePage(front, raws: [Int](repeating: raw, count: count), centi: centi)
    }

    /// 9 byte records of the low current fixture: current, five bytes, temperature.
    private func nineBytePage(_ front: Int, raws: [Int], centis: [Int]) -> [UInt8] {
        var page = header(front)
        for (raw, centi) in zip(raws, centis) { page += le(raw) + [0x44, 0xE0, 0x89, 0x8A, 0x13] + le(centi) }
        return page
    }

    private func nineBytePage(_ front: Int, _ count: Int, raw: Int, centi: Int) -> [UInt8] {
        return nineBytePage(front, raws: [Int](repeating: raw, count: count), centis: [Int](repeating: centi, count: count))
    }

    /// A live notification of a 9 byte sensor: one record and seven bytes of padding.
    private func nineByteNotify(_ dataNo: Int, raw: Int, centi: Int) -> [UInt8] {
        return nineBytePage(dataNo, 1, raw: raw, centi: centi) + [UInt8](repeating: 0, count: 7)
    }

    func testAColdSlotOfALiveReadAtAGuessedWidthIsNotPublished() throws {
        // 8 byte records, a learned width of 9, a low current stretch: read at 9, the last slot takes the
        // next record's current (900) for its temperature, 9.00 C.
        let front = 4320
        let page = eightBytePage(front, 7, raw: 900, centi: 3100)
        XCTAssertNil(OttaiParser.contentRecordSize(page))
        let slot = try XCTUnwrap(OttaiParser.frameRecords(page, learned: 9).last.flatMap(OttaiParser.parseRecord))
        XCTAssertEqual(slot.temperatureC, 9.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(slot.rawCurrent, OttaiOutputFilter.minRawCurrent)
        useSensor(minutes: front + 6, learned: 9)
        try deliver(page, live: true)
        XCTAssertEqual(pipeline.lastDataNo, -1)
    }

    func testAColdReadingIsKeptFromANotifyAndFromAFrameCutAtItsWidth() throws {
        let front = 4320
        useSensor(minutes: front + 12)
        // One record: nothing to misframe.
        try deliver(eightBytePage(front, 1, raw: 12_000, centi: 900), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, front)
        // A polled read of 9 byte records.
        try deliver(nineBytePage(front + 1, 9, raw: 12_000, centi: 900), live: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 9)
        // The two record answer to a short gap proves no width by its content.
        let pair = nineBytePage(front + 10, 2, raw: 12_000, centi: 900)
        XCTAssertNil(OttaiParser.contentRecordSize(pair))
        let result = try deliver(pair, live: false)
        XCTAssertEqual(pipeline.lastDataNo, front + 11)
        XCTAssertEqual(result.settled, [front + 10, front + 11])
    }

    func testAHistoryFrameCutAtALearnedWrongWidthIsLeftForARetry() throws {
        let front = 4320
        useSensor(minutes: front + 12, learned: 9)
        let result = try deliver(eightBytePage(front, 7, raw: 900, centi: 3100), live: false)
        XCTAssertEqual(pipeline.lastDataNo, -1)
        XCTAssertEqual(result.settled, [])
    }

    func testANotifyRefusedForItsWidthDoesNotHoldThePollDown() throws {
        let front = 4320
        useSensor(minutes: front + 6, learned: 9)
        let result = try deliver(eightBytePage(front, 7, raw: 900, centi: 3100), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, -1)
        XCTAssertEqual(result.notifyPoll, .askNow)
    }

    func testAColdFrameCutAtItsWidthKeepsItsReadingsBesideLowCurrentRecords() throws {
        // Half the records fail the vendor gate on current; the frame still holds together.
        let front = 4320
        useSensor(minutes: front + 6)
        let result = try deliver(
            nineBytePage(front, raws: [950, 12_000, 950, 12_500], centis: [900, 900, 900, 900]), live: false
        )
        XCTAssertEqual(pipeline.lastDataNo, front + 3)
        XCTAssertEqual(result.settled, [front, front + 1, front + 2, front + 3])
    }

    func testOlderHistoryCannotEvictTheEvidenceForAColdLiveNotify() throws {
        let front = 4320
        useSensor(minutes: front + 12, learned: 9)
        try deliver(nineBytePage(front, 9, raw: 12_000, centi: 900), live: true)
        for page in 0..<4 {
            try deliver(nineBytePage(front - 200 + page * 18, 18, raw: 12_000, centi: 3100), live: false)
        }
        let result = try deliver(nineByteNotify(front + 9, raw: 12_000, centi: 905), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 9)
        XCTAssertEqual(result.notifyPoll, .holdsDown)
    }

    func testASingleColdRecordIsBelievedOnlyWhenItContinuesAFramedOne() throws {
        let front = 4320
        useSensor(minutes: front + 12, learned: 9)
        // One record and its padding: nothing in the frame shows its width.
        var result = try deliver(nineByteNotify(front + 9, raw: 12_000, centi: 900), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, -1)
        XCTAssertEqual(result.notifyPoll, .askNow)
        // The polled read that shows it.
        try deliver(nineBytePage(front, 9, raw: 12_000, centi: 900), live: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 8)
        result = try deliver(nineByteNotify(front + 9, raw: 12_000, centi: 905), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 9)
        XCTAssertEqual(result.notifyPoll, .holdsDown)
        // A record that jumps away from it is not, nor one too far from any framed record.
        try deliver(nineByteNotify(front + 10, raw: 12_000, centi: 1_400), live: true, notify: true)
        try deliver(nineByteNotify(front + 20, raw: 12_000, centi: 905), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 9)
        // Exactly 3 C below the only framed record in reach still continues it (9.05 - 6.05 > 3.0 in doubles).
        try deliver(nineByteNotify(front + 14, raw: 12_000, centi: 605), live: true, notify: true)
        XCTAssertEqual(pipeline.lastDataNo, front + 14)
    }

    func testAShortFrameOfNineByteRecordsAtALearnedEightIsLeftForARetry() throws {
        let front = 4320
        useSensor(minutes: front + 6, learned: 8)
        let page = nineBytePage(front, 2, raw: 900, centi: 900)
        XCTAssertNil(OttaiParser.contentRecordSize(page))
        XCTAssertFalse(OttaiParser.frameRecords(page, learned: 8).compactMap(OttaiParser.parseRecord)
            .allSatisfy(OttaiParser.isRecordSane))
        let result = try deliver(page, live: false)
        XCTAssertEqual(result.settled, [])
    }

    func testPaddingAfterTheLastRecordDoesNotMakeAColdFrameDoubtful() throws {
        let front = 4320
        useSensor(minutes: front + 6)
        try deliver(eightBytePage(front, 3, raw: 12_000, centi: 900) + [UInt8](repeating: 0, count: 8), live: false)
        XCTAssertEqual(pipeline.lastDataNo, front + 2)
    }

    func testAFrameThatWinsTheWrongWidthWithThreeInFourValidIsStillDoubtful() throws {
        let front = 3295
        useSensor(minutes: front + 12)
        let page = eightBytePage(front, 5, raw: 900, centi: 3100)
        XCTAssertEqual(OttaiParser.contentRecordSize(page), 9)
        let result = try deliver(page, live: false)
        XCTAssertEqual(pipeline.lastDataNo, -1)
        XCTAssertEqual(result.settled, [])
    }

    func testAFrameCutAtTheWrongWidthThatPassesTheVendorGateIsStillDoubtful() throws {
        // Read at 9, five of six slots pass the vendor gate, and one reads 12.9 C.
        let front = 1132
        useSensor(minutes: front + 12)
        let page = eightBytePage(front, raws: [900, 900, 900, 900, 1030, 0x0405, 900], centi: 3100)
        XCTAssertEqual(OttaiParser.contentRecordSize(page), 9)
        let result = try deliver(page, live: false)
        for dataNo in [front + 1, front + 4, front + 5] {
            XCTAssertTrue(result.arrived.contains(dataNo))
            XCTAssertFalse(result.settled.contains(dataNo))
        }
    }

    func testAHistoryAnswerOfPaddingOnlyIsSettledAtOnce() throws {
        let front = 4320
        useSensor(minutes: front + 6, learned: 8)
        let result = try deliver(header(front) + [UInt8](repeating: 0, count: 16), live: false)
        XCTAssertEqual(pipeline.lastDataNo, -1)
        XCTAssertFalse(result.arrived.isEmpty)
        XCTAssertEqual(result.settled, result.arrived)
    }

    func testAFastColdDropInALongFrameIsStored() throws {
        // Into cold water: 4 C a minute, below the 15 C the width doubt guards.
        let front = 4320
        useSensor(minutes: front + 6, learned: 9)
        try deliver(
            nineBytePage(front, raws: [Int](repeating: 12_000, count: 5), centis: [1700, 1300, 900, 900, 900]), live: false
        )
        XCTAssertEqual(pipeline.lastDataNo, front + 4)
    }
}

// MARK: - Vectors

enum OttaiSessionVectors {

    static let timing: [String] = [
        "FRESH|1760000000000|1760000000000|true",
        "FRESH|1760000000000|1759999820000|true",
        "FRESH|1760000000000|1759999819999|false",
        "FRESH|1760000000000|1760000180000|true",
        "FRESH|1760000000000|1760000180001|false",
        "FRESH|0|1760000000000|false",
        "FRESH|1760000000000|0|false",
        "FRESH|1760000000000|-5|false",
        "ARRIVALSTART|0|1760000000000|1760000000000",
        "ANCHORED|1759940000000|0|1760000000000|1759940000000",
        "ANCHORED|1760000000000|0|1760000000000|1760000000000",
        "ANCHORED|1760000180000|0|1760000000000|1760000000000",
        "ARRIVALSTART|1|1760000000000|1759999940000",
        "ANCHORED|1759940000000|1|1760000000000|1759940060000",
        "ANCHORED|1760000000000|1|1760000000000|1760000000000",
        "ANCHORED|1760000180000|1|1760000000000|1760000000000",
        "ARRIVALSTART|500|1760000000000|1759970000000",
        "ANCHORED|1759940000000|500|1760000000000|1759970000000",
        "ANCHORED|1760000000000|500|1760000000000|1760000000000",
        "ANCHORED|1760000180000|500|1760000000000|1760000000000",
        "ARRIVALSTART|65535|1760000000000|1756067900000",
        "ANCHORED|1759940000000|65535|1760000000000|1760000000000",
        "ANCHORED|1760000000000|65535|1760000000000|1760000000000",
        "ANCHORED|1760000180000|65535|1760000000000|1760000000000",
        "ARRIVALSTART|12|0|-720000",
        "ANCHORED|1759940000000|12|0|0",
        "ANCHORED|1760000000000|12|0|0",
        "ANCHORED|1760000180000|12|0|0",
        "MONITOR|1760000000000|1760000000000|true",
        "MONITOR|1759999880000|1760000000000|true",
        "MONITOR|1759999879999|1760000000000|false",
        "MONITOR|1760000000001|1760000000000|false",
        "MONITOR|0|1760000000000|false",
        "MONITOR|-3|1760000000000|false",
        "READLIVE|1760000000000|0|true",
        "READLIVE|1760000000000|1759999940001|false",
        "READLIVE|1760000000000|1759999940000|true",
        "READLIVE|1760000000000|1760000005000|true",
        "READLIVE|1760000000000|1759999400000|true",
        "ADJ|-1|0|5|100|false",
        "ADJ|10|0|11|0|true",
        "ADJ|10|0|12|0|true",
        "ADJ|10|0|13|0|false",
        "ADJ|10|0|10|0|false",
        "ADJ|10|0|9|0|false",
        "ADJ|10|1760000000000|15|1760000135000|true",
        "ADJ|10|1760000000000|15|1760000135001|false",
        "ADJ|10|1760000000000|15|1760000000001|true",
        "ADJ|10|1760000000000|15|1760000000000|false",
        "ADJ|10|1760000000000|3|1759999999999|false",
        "ADJ|10|0|15|1760000000000|false",
        "AHEAD|-1|5|false|-1",
        "AHEAD|100|5|false|100",
        "AHEAD|126|5|true|-1",
        "AHEAD|125|5|false|125",
        "AHEAD|130|-1|false|130",
        "AHEAD|5000|5000|false|5000",
        "AHEAD|0|0|false|0",
        "RETRIES|2|10|-1|0",
        "RETRIES|2|10|10|2",
        "RETRIES|2|9|10|2",
        "RETRIES|0|11|10|0",
        "RETRIES|3|1|0|0",
        "GAP|10|20|2147483647|11-20",
        "GAP|-1|20|2147483647|NULL",
        "GAP|10|11|2147483647|NULL",
        "GAP|10|10|2147483647|NULL",
        "GAP|10|0|2147483647|NULL",
        "GAP|10|251|2147483647|11-251",
        "GAP|10|250|2147483647|11-250",
        "GAP|10|12|11|NULL",
        "GAP|10|12|12|11-12",
        "GAP|0|3|100|1-3",
        "CEIL|0|1760000000000|0|true|2147483647",
        "CEIL|0|1760000000000|0|false|2147483647",
        "CEIL|0|1760000000000|500|false|620",
        "CEIL|0|1760000000000|500|true|2147483647",
        "CEIL|1759999400000|1760000000000|0|true|130",
        "CEIL|1759999400000|1760000000000|500|false|130",
        "CEIL|1760000000000|1760000000000|500|true|2147483647",
        "CEIL|1760000000001|1760000000000|500|false|620",
        "CEIL|1|4611686018427387903|0|true|1073741943",
        "CEIL|1759820000000|1760000000000|9|false|3120",
        "DISTRUST|0|false",
        "DISTRUST|1|false",
        "DISTRUST|2|false",
        "DISTRUST|3|true",
        "DISTRUST|4|true",
        "DISTRUST|5|true",
        "COR|agree|0|seed|1759982000000|1759982090000|1759981970000",
        "COR|agree|1|live|1759982000000|301|1760000030000|0|1759981970000",
        "COR|agree|2|live|1759982000000|302|1760000085000|1759981970000|1759981970000",
        "COR|agree|3|live|1759982000000|303|1760000135000|0|1759981970000",
        "COR|late-seed|0|seed|1759988000000|1759988050000|1759987940000",
        "COR|late-seed|1|live|1759988000000|10|1759988580000|0|1759987940000",
        "COR|late-seed|2|live|1759988000000|11|1759988640000|1759987980000|1759987940000",
        "COR|late-seed|3|live|1759988000000|12|1759988700000|0|1759987940000",
        "COR|disagree|0|seed|1759994000000|1760000000000|1759999880000",
        "COR|disagree|1|live|1759994000000|50|1759996870000|0|1759999880000",
        "COR|disagree|2|live|1759994000000|51|1759997050000|0|1759999880000",
        "COR|disagree|3|live|1759994000000|52|1759997320000|0|1759999880000",
        "COR|replay|0|seed|1759994000000|1759994080000|1759993960000",
        "COR|replay|1|live|1759994000000|60|1759997580000|0|1759993960000",
        "COR|replay|2|live|1759994000000|60|1759997590000|0|1759993960000",
        "COR|replay|3|live|1759994000000|59|1759997595000|0|1759993960000",
        "COR|bad|0|live|0|5|1760000000000|0|0",
        "COR|bad|1|live|1760000000000|-1|1760000000000|0|0",
        "COR|bad|2|live|1760000000000|5|0|0|0",
        "COR|bad|3|seed|0|-5|0",
        "COR|stale-pending|0|seed|1759994000000|1759994090000|1759993970000",
        "COR|stale-pending|1|live|1759994000000|70|1759998170000|0|1759993970000",
        "COR|stale-pending|2|live|1759994000000|71|1759998470000|0|1759994090000",
        "COR|stale-pending|3|live|1759994000000|72|1759998540000|0|1759994100000",
        "PERCENT|0|270|1000|27",
        "PERCENT|-1|10|100|-1",
        "PERCENT|5|5|5|-1",
        "PERCENT|0|1000|1000|99",
        "PERCENT|0|-5|100|0",
        "PERCENT|100|370|1000|30",
        "PERCENT|0|999|1000|99",
        "PERCENT|10|3|50|0",
        "PERCENT|0|1|3|33",
        "POLLDOWN|empty|false",
        "POLLDOWN|valid|true",
        "POLLDOWN|zero|false",
        "POLLDOWN|invalid|false",
        "POLLDOWN|last|true"
    ]

    /// `name|activeTimeMs|nowMs`
    static let scenarios: [String] = [
        "anchor|0|1760000000000",
        "known|1759740800000|1760000000000",
        "continuity|0|1760000000000",
        "history|1759992800000|1760000000000",
        "misframed|1759996400000|1760000000000",
        "ahead|0|1760000000000",
        "noanchor|0|1760000000000",
        "evict|0|1760000000000",
        "warmup|0|1760000000000"
    ]

    /// `name|step|live|notify|receivedAtMs|nowMs|methodBlank|readings|emitted|misframed|dropped|arrived|settled|state|trace`;
    /// a reading is `dataNo:glucoseDoubleBits:rawCurrent:temperatureDoubleBits:runtimeSec:monitorMs:valid`.
    static let steps: [String] = [
        "anchor|0|1|1|1760000060000|1760000060000|0|500:4016000000000000:12000:4040000000000000:30000:0:1|1760000060000:42c60000:500:12000:1|0|0|500|500|500,1759970060000,1,0,500,1760000060000,40b00000,12000,0,500,1760000060000,0,0,1,1760000060000|A:500:1760000060000",
        "anchor|1|1|0|1760000122000|1760000122000|0|501:4016666666666666:12030:4040000000000000:30060:0:1|1760000120000:42c99999:501:12030:1|0|0|501|501|501,1759970060000,1,1759970062000,501,1760000120000,40b33333,12030,0,501,1760000120000,0,0,1,1760000122000|A:501:1760000120000",
        "anchor|2|1|1|1760000186000|1760000186000|0|502:4016cccccccccccd:12060:4040000000000000:30120:0:1|1760000180000:42cd3333:502:12060:1|0|0|502|502|502,1759970060000,1,1759970062000,502,1760000180000,40b66666,12060,0,502,1760000180000,0,0,1,1760000186000|A:502:1760000180000",
        "anchor|3|1|0|1760000246000|1760000246000|0|503:4017333333333333:12090:4040000000000000:30180:0:1|1760000240000:42d0cccd:503:12090:1|0|0|503|503|503,1759970060000,1,1759970062000,503,1760000240000,40b9999a,12090,0,503,1760000240000,0,0,1,1760000246000|A:503:1760000240000",
        "anchor|4|1|1|1760000308000|1760000308000|0|504:401799999999999a:12120:4040000000000000:30240:0:1|1760000300000:42d46667:504:12120:1|0|0|504|504|504,1759970060000,1,1759970062000,504,1760000300000,40bccccd,12120,0,504,1760000300000,0,0,1,1760000308000|A:504:1760000300000",
        "anchor|5|1|0|1760000372000|1760000372000|0|505:4018000000000000:12150:4040000000000000:30300:0:1|1760000360000:42d80000:505:12150:1|0|0|505|505|505,1759970060000,1,1759970062000,505,1760000360000,40c00000,12150,0,505,1760000360000,0,0,1,1760000372000|A:505:1760000360000",
        "anchor|6|1|0|1760000402000|1760000402000|0|505:4018000000000000:12150:4040000000000000:30300:0:1|1760000360000:42d80000:505:12150:1|0|0|505|505|505,1759970060000,1,1759970062000,505,1760000360000,40c00000,12150,0,505,1760000360000,0,0,1,1760000402000|A:505:1760000360000",
        "anchor|7|1|0|1760000492000|1760000492000|0|508:4018cccccccccccd:12400:4040000000000000:30480:0:1|1760000492000:42df3333:508:12400:1|0|0|508|508|508,1759970060000,1,1759970062000,508,1760000492000,40c66666,12400,0,508,1760000492000,0,0,1,1760000492000|A:508:1760000492000",
        "anchor|8|1|0|1760000552000|1760000552000|0|509:4019333333333333:12420:4040000000000000:30540:0:1|1760000552000:42e2cccd:509:12420:1|0|0|509|509|509,1759970012000,1,1759970062000,509,1760000552000,40c9999a,12420,0,509,1760000552000,0,0,1,1760000552000|A:509:1760000552000",
        "known|0|0|0|1759741700000|1759741700000|0|0:4014000000000000:11000:4040000000000000:0:1759740800000:1;1:4014333333333333:11010:4040000000000000:60:1759740860000:1;2:4014666666666666:11020:4040000000000000:120:1759740920000:1;3:401499999999999a:11030:4040000000000000:180:1759740980000:1;4:4014cccccccccccd:11040:4040000000000000:240:1759741040000:1;5:4015000000000000:11050:4040000000000000:300:1759741100000:1;6:4015333333333333:11060:4040000000000000:360:1759741160000:1;7:4015666666666666:11070:4040000000000000:420:1759741220000:1;8:401599999999999a:11080:4040000000000000:480:1759741280000:1;9:4015cccccccccccd:11090:4040000000000000:540:1759741340000:1;10:4016000000000000:11100:4040000000000000:600:1759741400000:1;11:4016333333333333:11110:4040000000000000:660:1759741460000:1;12:4016666666666666:11120:4040000000000000:720:1759741520000:1;13:401699999999999a:11130:4040000000000000:780:1759741580000:1;14:4016cccccccccccd:11140:4040000000000000:840:1759741640000:1|1759741400000:42c60000:10:11100:0,1759741460000:42c7cccd:11:11110:0,1759741520000:42c99999:12:11120:0,1759741580000:42cb6667:13:11130:0,1759741640000:42cd3333:14:11140:0|0|0|0,1,2,3,4,5,6,7,8,9,10,11,12,13,14|0,1,2,3,4,5,6,7,8,9,10,11,12,13,14|14,1759740800000,0,1759740800000,14,1759741640000,40b66666,11140,0,14,1759741640000,0,0,0,0|R:0:warmup,R:1:warmup,R:2:warmup,R:3:warmup,R:4:warmup,R:5:warmup,R:6:warmup,R:7:warmup,R:8:warmup,R:9:warmup,A:10:1759741400000,A:11:1759741460000,A:12:1759741520000,A:13:1759741580000,A:14:1759741640000",
        "known|1|1|1|1760000000000|1760000000000|0|4320:4018666666666666:13000:4040000000000000:259200:1760000000000:1|1760000000000:42db9999:4320:13000:1|0|0|4320|4320|4320,1759740800000,1,1759740800000,4320,1760000000000,40c33333,13000,0,4320,1760000000000,0,0,1,1760000000000|A:4320:1760000000000",
        "known|2|1|1|1760000060000|1760000060000|0|4321:4018cccccccccccd:13100:4040000000000000:259260:1760000060000:1|1760000060000:42df3333:4321:13100:1|0|0|4321|4321|4321,1759740800000,1,1759740800000,4321,1760000060000,40c66666,13100,0,4321,1760000060000,0,0,1,1760000060000|A:4321:1760000060000",
        "known|3|1|0|1760000320000|1760000320000|0|4322:4019333333333333:13200:4040000000000000:259320:1760000120000:1|1760000120000:42e2cccd:4322:13200:0|0|0|4322|4322|4322,1759740800000,1,1759740800000,4322,1760000120000,40c9999a,13200,0,4322,1760000120000,0,0,1,1760000320000|A:4322:1760000120000",
        "continuity|0|1|1|1760000000000|1760000000000|0|300:4014000000000000:10000:4040000000000000:18000:0:1|1760000000000:42b40000:300:10000:1|0|0|300|300|300,1759982000000,1,0,300,1760000000000,40a00000,10000,0,300,1760000000000,0,0,1,1760000000000|A:300:1760000000000",
        "continuity|1|1|1|1760000060000|1760000060000|0|301:4014666666666666:10050:4040000000000000:18060:0:1|1760000060000:42b79999:301:10050:1|0|0|301|301|301,1759982000000,1,1759982000000,301,1760000060000,40a33333,10050,0,301,1760000060000,0,0,1,1760000060000|A:301:1760000060000",
        "continuity|2|1|1|1760000120000|1760000120000|0|302:4020000000000000:13000:4040000000000000:18120:0:1||0|0|302|302|301,1759982000000,1,1759982000000,301,1760000060000,40a33333,10050,1,302,1760000120000,0,0,1,1760000120000|R:302:continuity-prev",
        "continuity|3|1|1|1760000180000|1760000180000|0|303:4020333333333333:13050:4040000000000000:18180:0:1||0|0|303|303|301,1759982000000,1,1759982000000,301,1760000060000,40a33333,10050,2,303,1760000180000,0,0,1,1760000180000|R:303:continuity-prev",
        "continuity|4|1|1|1760000240000|1760000240000|0|304:4020666666666666:13100:4040000000000000:18240:0:1||0|0|304|304|301,1759982000000,1,1759982000000,301,1760000060000,40a33333,10050,3,304,1760000240000,0,0,1,1760000240000|R:304:continuity-prev",
        "continuity|5|1|1|1760000300000|1760000300000|0|305:402099999999999a:13120:4040000000000000:18300:0:1|1760000300000:43156667:305:13120:1|0|0|305|305|305,1759982000000,1,1759982000000,305,1760000300000,4104cccd,13120,0,305,1760000300000,0,0,1,1760000300000|A:305:1760000300000",
        "continuity|6|1|1|1760000360000|1760000360000|0|306:4020cccccccccccd:13140:4040000000000000:18360:0:1|1760000360000:43173333:306:13140:1|0|0|306|306|306,1759982000000,1,1759982000000,306,1760000360000,41066666,13140,0,306,1760000360000,0,0,1,1760000360000|A:306:1760000360000",
        "continuity|7|1|0|1760000370000|1760000370000|0|306:4020cccccccccccd:13140:4040000000000000:18360:0:1|1760000360000:43173333:306:13140:1|0|0|306|306|306,1759982000000,1,1759982000000,306,1760000360000,41066666,13140,0,306,1760000360000,0,0,1,1760000370000|A:306:1760000360000",
        // Settled differs from the Kotlin harness since Glucy 5961c59cf: a frame with records past the ceiling
        // (65535 and 620 here) is width-doubtful, so the ones refused on their merits are not settled.
        "history|0|0|0|1760000000000|1760000000000|0|20:4014000000000000:10000:4040000000000000:1200:1759994000000:1;21:4014666666666666:10040:4040000000000000:1260:1759994060000:1;22:4022000000000000:14000:4040000000000000:1320:1759994120000:1;23:4014cccccccccccd:10080:4040000000000000:1380:1759994180000:1;24:4014cccccccccccd:10090:4040000000000000:1440:1759994240000:1;25:4015333333333333:800:4040000000000000:1500:1759994300000:1;26:4015333333333333:10100:4049000000000000:1560:1759994360000:1;27:0000000000000000:10100:4040000000000000:1620:1759994420000:1;28:401599999999999a:10110:4040000000000000:1680:1759994480000:1;65535:401599999999999a:10110:4040000000000000:3932100:1763924900000:0;620:4016000000000000:10120:4040000000000000:37200:1760030000000:1|1759994000000:42b40000:20:10000:0,1759994060000:42b79999:21:10040:0,1759994180000:42bb3333:23:10080:0,1759994240000:42bb3333:24:10090:0,1759994480000:42c26667:28:10110:0|0|2|20,21,22,23,24,25,26,27,28|20,21,23,24,28|28,1759992800000,0,1759992800000,28,1759994480000,40accccd,10110,0,28,1759994480000,0,0,0,0|A:20:1759994000000,A:21:1759994060000,R:22:continuity-prev,A:23:1759994180000,A:24:1759994240000,R:25:hard-raw=800,R:26:hard-temp=50.0,R:27:hard-glucose=0.0,A:28:1759994480000",
        "history|1|0|0|1760000001000|1760000001000|0|2:4022000000000000:14000:4040000000000000:120:1759992920000:1;3:4014000000000000:10000:4040000000000000:180:1759992980000:1;4:4014000000000000:10010:4040000000000000:240:1759993040000:1||0|0|2,3,4|2,3,4|28,1759992800000,0,1759992800000,28,1759994480000,40accccd,10110,0,28,1759994480000,0,0,0,0|R:2:warmup,R:3:warmup,R:4:warmup",
        "misframed|0|0|0|1760000000000|1760000000000|0|100:0000000000000000:200:4058c00000000000:6000:1760002400000:1;101:0000000000000000:201:4058c00000000000:6060:1760002460000:1;102:0000000000000000:202:4058c00000000000:6120:1760002520000:1;103:0000000000000000:203:4058c00000000000:6180:1760002580000:1;104:0000000000000000:204:4058c00000000000:6240:1760002640000:1;105:0000000000000000:205:4058c00000000000:6300:1760002700000:1;106:0000000000000000:206:4058c00000000000:6360:1760002760000:1;107:0000000000000000:207:4058c00000000000:6420:1760002820000:1;108:0000000000000000:208:4058c00000000000:6480:1760002880000:1;109:0000000000000000:209:4058c00000000000:6540:1760002940000:1||1|0|||-1,0,0,1759996400000,-1,0,00000000,0,0,-1,0,0,0,0,0|",
        "misframed|1|1|1|1760000000000|1760000000000|0|5000:4014000000000000:10000:4040000000000000:300000:1760296400000:1||0|1|||-1,0,0,1759996400000,-1,0,00000000,0,0,-1,0,1,0,0,0|",
        "misframed|2|1|1|1760000060000|1760000060000|0|5001:4014000000000000:10000:4040000000000000:300060:1760296460000:1||0|1|||-1,0,0,1759996400000,-1,0,00000000,0,0,-1,0,2,0,0,0|",
        "misframed|3|1|1|1760000120000|1760000120000|0|5002:4014000000000000:10000:4040000000000000:300120:1760296520000:1||0|1|||-1,0,0,1759996400000,-1,0,00000000,0,0,-1,0,3,1,0,0|",
        "misframed|4|1|1|1760000180000|1760000180000|0|5003:4014000000000000:10000:4040000000000000:300180:1760296580000:1|1760000180000:42b40000:5003:10000:1|0|0|5003|5003|5003,1759700000000,1,1759996400000,5003,1760000180000,40a00000,10000,0,5003,1760000180000,3,1,1,1760000180000|A:5003:1760000180000",
        "misframed|5|1|1|1760000300000|1760000300000|0|5004:4014000000000000:10000:4040000000000000:300240:1760296640000:1|1760000240000:42b40000:5004:10000:1|0|0|5004|5004|5004,1759700000000,1,1759996400000,5004,1760000240000,40a00000,10000,0,5004,1760000240000,3,1,1,1760000300000|A:5004:1760000240000",
        "ahead|0|1|1|1760000000000|1760000000000|0|2000:4014000000000000:10000:4040000000000000:120000:0:1|1760000000000:42b40000:2000:10000:1|0|0|2000|2000|2000,1759880000000,1,0,2000,1760000000000,40a00000,10000,0,2000,1760000000000,0,0,1,1760000000000|A:2000:1760000000000",
        "ahead|1|1|1|1760000060000|1760000060000|0|40:4014000000000000:10000:4040000000000000:2400:0:1|1759882400000:42b40000:40:10000:0|0|0|40|40|40,1759880000000,1,0,2000,1760000000000,40a00000,10000,0,2000,1760000000000,0,0,1,1760000060000|A:40:1759882400000",
        "ahead|2|0|0|1760000120000|1760000120000|0|30:4014000000000000:10000:4040000000000000:1800:0:1;31:4014000000000000:10001:4040000000000000:1860:0:1|1759881800000:42b40000:30:10000:0,1759881860000:42b40000:31:10001:0|0|0|30,31|30,31|40,1759880000000,1,0,2000,1760000000000,40a00000,10000,0,2000,1760000000000,0,0,1,1760000060000|A:30:1759881800000,A:31:1759881860000",
        "ahead|3|1|1|1760000180000|1760000180000|1|41:4014000000000000:10020:4040000000000000:2460:0:1||0|0|41||40,1759880000000,1,0,2000,1760000000000,40a00000,10000,0,2000,1760000000000,0,0,1,1760000180000|N:41",
        "noanchor|0|0|0|1760000000000|1760000000000|0|10:4014000000000000:10000:4040000000000000:600:0:1;11:4014000000000000:10010:4040000000000000:660:0:1||0|0|10,11||-1,0,0,0,-1,0,00000000,0,0,-1,0,0,0,0,0|S:10:no-anchor,S:11:no-anchor",
        "noanchor|1|1|1|1760000060000|1760000060000|0|12:4014000000000000:10020:4040000000000000:720:0:1|1760000060000:42b40000:12:10020:1|0|0|12|12|12,1759999340000,1,0,12,1760000060000,40a00000,10020,0,12,1760000060000,0,0,1,1760000060000|A:12:1760000060000",
        "noanchor|2|0|0|1760000120000|1760000120000|0|10:4014000000000000:10000:4040000000000000:600:0:1;11:4014000000000000:10010:4040000000000000:660:0:1;13:4014cccccccccccd:10030:4040000000000000:780:0:1|1759999940000:42b40000:10:10000:0,1760000000000:42b40000:11:10010:0,1760000120000:42bb3333:13:10030:0|0|0|10,11,13|10,11,13|13,1759999340000,1,0,13,1760000120000,40a66666,10030,0,13,1760000120000,0,0,1,1760000060000|A:10:1759999940000,A:11:1760000000000,A:13:1760000120000",
        "evict|0|1|0|1760000000000|1760000000000|0|1000:4014000000000000:10000:4040000000000000:60000:0:1|1760000000000:42b40000:1000:10000:1|0|0|1000|1000|1000,1759940000000,1,0,1000,1760000000000,40a00000,10000,0,1000,1760000000000,0,0,0,1760000000000|A:1000:1760000000000",
        "evict|1|1|0|1760000060000|1760000060000|0|1001:40140a3d70a3d70a:10001:4040000000000000:60060:0:1|1760000060000:42b45c2a:1001:10001:1|0|0|1001|1001|1001,1759940000000,1,1759940000000,1001,1760000060000,40a051ec,10001,0,1001,1760000060000,0,0,0,1760000060000|A:1001:1760000060000",
        "evict|2|1|0|1760000120000|1760000120000|0|1002:4014147ae147ae14:10002:4040000000000000:60120:0:1|1760000120000:42b4b852:1002:10002:1|0|0|1002|1002|1002,1759940000000,1,1759940000000,1002,1760000120000,40a0a3d7,10002,0,1002,1760000120000,0,0,0,1760000120000|A:1002:1760000120000",
        "evict|3|1|0|1760000180000|1760000180000|0|1003:40141eb851eb851f:10003:4040000000000000:60180:0:1|1760000180000:42b5147b:1003:10003:1|0|0|1003|1003|1003,1759940000000,1,1759940000000,1003,1760000180000,40a0f5c3,10003,0,1003,1760000180000,0,0,0,1760000180000|A:1003:1760000180000",
        "evict|4|1|0|1760000240000|1760000240000|0|1004:401428f5c28f5c29:10004:4040000000000000:60240:0:1|1760000240000:42b570a4:1004:10004:1|0|0|1004|1004|1004,1759940000000,1,1759940000000,1004,1760000240000,40a147ae,10004,0,1004,1760000240000,0,0,0,1760000240000|A:1004:1760000240000",
        "evict|5|1|0|1760000300000|1760000300000|0|1005:4014333333333333:10005:4040000000000000:60300:0:1|1760000300000:42b5cccd:1005:10005:1|0|0|1005|1005|1005,1759940000000,1,1759940000000,1005,1760000300000,40a1999a,10005,0,1005,1760000300000,0,0,0,1760000300000|A:1005:1760000300000",
        "evict|6|1|0|1760000360000|1760000360000|0|1006:40143d70a3d70a3d:10006:4040000000000000:60360:0:1|1760000360000:42b628f6:1006:10006:1|0|0|1006|1006|1006,1759940000000,1,1759940000000,1006,1760000360000,40a1eb85,10006,0,1006,1760000360000,0,0,0,1760000360000|A:1006:1760000360000",
        "evict|7|1|0|1760000420000|1760000420000|0|1007:401447ae147ae148:10007:4040000000000000:60420:0:1|1760000420000:42b6851f:1007:10007:1|0|0|1007|1007|1007,1759940000000,1,1759940000000,1007,1760000420000,40a23d71,10007,0,1007,1760000420000,0,0,0,1760000420000|A:1007:1760000420000",
        "evict|8|1|0|1760000480000|1760000480000|0|1008:401451eb851eb852:10008:4040000000000000:60480:0:1|1760000480000:42b6e148:1008:10008:1|0|0|1008|1008|1008,1759940000000,1,1759940000000,1008,1760000480000,40a28f5c,10008,0,1008,1760000480000,0,0,0,1760000480000|A:1008:1760000480000",
        "evict|9|1|0|1760000540000|1760000540000|0|1009:40145c28f5c28f5c:10009:4040000000000000:60540:0:1|1760000540000:42b73d71:1009:10009:1|0|0|1009|1009|1009,1759940000000,1,1759940000000,1009,1760000540000,40a2e148,10009,0,1009,1760000540000,0,0,0,1760000540000|A:1009:1760000540000",
        "evict|10|1|0|1760000600000|1760000600000|0|1010:4014666666666666:10010:4040000000000000:60600:0:1|1760000600000:42b79999:1010:10010:1|0|0|1010|1010|1010,1759940000000,1,1759940000000,1010,1760000600000,40a33333,10010,0,1010,1760000600000,0,0,0,1760000600000|A:1010:1760000600000",
        "evict|11|1|0|1760000660000|1760000660000|0|1011:401470a3d70a3d71:10011:4040000000000000:60660:0:1|1760000660000:42b7f5c3:1011:10011:1|0|0|1011|1011|1011,1759940000000,1,1759940000000,1011,1760000660000,40a3851f,10011,0,1011,1760000660000,0,0,0,1760000660000|A:1011:1760000660000",
        "evict|12|1|0|1760000720000|1760000720000|0|1012:40147ae147ae147b:10012:4040000000000000:60720:0:1|1760000720000:42b851eb:1012:10012:1|0|0|1012|1012|1012,1759940000000,1,1759940000000,1012,1760000720000,40a3d70a,10012,0,1012,1760000720000,0,0,0,1760000720000|A:1012:1760000720000",
        "evict|13|1|0|1760000780000|1760000780000|0|1013:4014851eb851eb85:10013:4040000000000000:60780:0:1|1760000780000:42b8ae15:1013:10013:1|0|0|1013|1013|1013,1759940000000,1,1759940000000,1013,1760000780000,40a428f6,10013,0,1013,1760000780000,0,0,0,1760000780000|A:1013:1760000780000",
        "evict|14|1|0|1760000840000|1760000840000|0|1014:40148f5c28f5c28f:10014:4040000000000000:60840:0:1|1760000840000:42b90a3d:1014:10014:1|0|0|1014|1014|1014,1759940000000,1,1759940000000,1014,1760000840000,40a47ae1,10014,0,1014,1760000840000,0,0,0,1760000840000|A:1014:1760000840000",
        "evict|15|1|0|1760000900000|1760000900000|0|1015:401499999999999a:10015:4040000000000000:60900:0:1|1760000900000:42b96667:1015:10015:1|0|0|1015|1015|1015,1759940000000,1,1759940000000,1015,1760000900000,40a4cccd,10015,0,1015,1760000900000,0,0,0,1760000900000|A:1015:1760000900000",
        "evict|16|1|0|1760000960000|1760000960000|0|1016:4014a3d70a3d70a4:10016:4040000000000000:60960:0:1|1760000960000:42b9c28f:1016:10016:1|0|0|1016|1016|1016,1759940000000,1,1759940000000,1016,1760000960000,40a51eb8,10016,0,1016,1760000960000,0,0,0,1760000960000|A:1016:1760000960000",
        "evict|17|1|0|1760001020000|1760001020000|0|1017:4014ae147ae147ae:10017:4040000000000000:61020:0:1|1760001020000:42ba1eb8:1017:10017:1|0|0|1017|1017|1017,1759940000000,1,1759940000000,1017,1760001020000,40a570a4,10017,0,1017,1760001020000,0,0,0,1760001020000|A:1017:1760001020000",
        "evict|18|1|0|1760001080000|1760001080000|0|1018:4014b851eb851eb8:10018:4040000000000000:61080:0:1|1760001080000:42ba7ae1:1018:10018:1|0|0|1018|1018|1018,1759940000000,1,1759940000000,1018,1760001080000,40a5c28f,10018,0,1018,1760001080000,0,0,0,1760001080000|A:1018:1760001080000",
        "evict|19|1|0|1760001140000|1760001140000|0|1019:4014c28f5c28f5c3:10019:4040000000000000:61140:0:1|1760001140000:42bad70a:1019:10019:1|0|0|1019|1019|1019,1759940000000,1,1759940000000,1019,1760001140000,40a6147b,10019,0,1019,1760001140000,0,0,0,1760001140000|A:1019:1760001140000",
        "evict|20|1|0|1760001200000|1760001200000|0|1020:4014cccccccccccd:10020:4040000000000000:61200:0:1|1760001200000:42bb3333:1020:10020:1|0|0|1020|1020|1020,1759940000000,1,1759940000000,1020,1760001200000,40a66666,10020,0,1020,1760001200000,0,0,0,1760001200000|A:1020:1760001200000",
        "evict|21|1|0|1760001260000|1760001260000|0|1021:4014d70a3d70a3d7:10021:4040000000000000:61260:0:1|1760001260000:42bb8f5c:1021:10021:1|0|0|1021|1021|1021,1759940000000,1,1759940000000,1021,1760001260000,40a6b852,10021,0,1021,1760001260000,0,0,0,1760001260000|A:1021:1760001260000",
        "evict|22|1|0|1760001320000|1760001320000|0|1022:4014e147ae147ae1:10022:4040000000000000:61320:0:1|1760001320000:42bbeb85:1022:10022:1|0|0|1022|1022|1022,1759940000000,1,1759940000000,1022,1760001320000,40a70a3d,10022,0,1022,1760001320000,0,0,0,1760001320000|A:1022:1760001320000",
        "evict|23|1|0|1760001380000|1760001380000|0|1023:4014eb851eb851ec:10023:4040000000000000:61380:0:1|1760001380000:42bc47ae:1023:10023:1|0|0|1023|1023|1023,1759940000000,1,1759940000000,1023,1760001380000,40a75c29,10023,0,1023,1760001380000,0,0,0,1760001380000|A:1023:1760001380000",
        "evict|24|1|0|1760001440000|1760001440000|0|1024:4014f5c28f5c28f6:10024:4040000000000000:61440:0:1|1760001440000:42bca3d6:1024:10024:1|0|0|1024|1024|1024,1759940000000,1,1759940000000,1024,1760001440000,40a7ae14,10024,0,1024,1760001440000,0,0,0,1760001440000|A:1024:1760001440000",
        "evict|25|1|0|1760001500000|1760001500000|0|1025:4015000000000000:10025:4040000000000000:61500:0:1|1760001500000:42bd0000:1025:10025:1|0|0|1025|1025|1025,1759940000000,1,1759940000000,1025,1760001500000,40a80000,10025,0,1025,1760001500000,0,0,0,1760001500000|A:1025:1760001500000",
        "evict|26|1|0|1760001560000|1760001560000|0|1026:40150a3d70a3d70a:10026:4040000000000000:61560:0:1|1760001560000:42bd5c2a:1026:10026:1|0|0|1026|1026|1026,1759940000000,1,1759940000000,1026,1760001560000,40a851ec,10026,0,1026,1760001560000,0,0,0,1760001560000|A:1026:1760001560000",
        "evict|27|1|0|1760001620000|1760001620000|0|1027:4015147ae147ae14:10027:4040000000000000:61620:0:1|1760001620000:42bdb852:1027:10027:1|0|0|1027|1027|1027,1759940000000,1,1759940000000,1027,1760001620000,40a8a3d7,10027,0,1027,1760001620000,0,0,0,1760001620000|A:1027:1760001620000",
        "evict|28|1|0|1760001680000|1760001680000|0|1028:40151eb851eb851f:10028:4040000000000000:61680:0:1|1760001680000:42be147b:1028:10028:1|0|0|1028|1028|1028,1759940000000,1,1759940000000,1028,1760001680000,40a8f5c3,10028,0,1028,1760001680000,0,0,0,1760001680000|A:1028:1760001680000",
        "evict|29|1|0|1760001740000|1760001740000|0|1029:401528f5c28f5c29:10029:4040000000000000:61740:0:1|1760001740000:42be70a4:1029:10029:1|0|0|1029|1029|1029,1759940000000,1,1759940000000,1029,1760001740000,40a947ae,10029,0,1029,1760001740000,0,0,0,1760001740000|A:1029:1760001740000",
        "evict|30|1|0|1760001800000|1760001800000|0|1030:4015333333333333:10030:4040000000000000:61800:0:1|1760001800000:42becccd:1030:10030:1|0|0|1030|1030|1030,1759940000000,1,1759940000000,1030,1760001800000,40a9999a,10030,0,1030,1760001800000,0,0,0,1760001800000|A:1030:1760001800000",
        "evict|31|1|0|1760001860000|1760001860000|0|1031:40153d70a3d70a3d:10031:4040000000000000:61860:0:1|1760001860000:42bf28f6:1031:10031:1|0|0|1031|1031|1031,1759940000000,1,1759940000000,1031,1760001860000,40a9eb85,10031,0,1031,1760001860000,0,0,0,1760001860000|A:1031:1760001860000",
        "evict|32|1|0|1760001920000|1760001920000|0|1032:401547ae147ae148:10032:4040000000000000:61920:0:1|1760001920000:42bf851f:1032:10032:1|0|0|1032|1032|1032,1759940000000,1,1759940000000,1032,1760001920000,40aa3d71,10032,0,1032,1760001920000,0,0,0,1760001920000|A:1032:1760001920000",
        "evict|33|1|0|1760001980000|1760001980000|0|1033:401551eb851eb852:10033:4040000000000000:61980:0:1|1760001980000:42bfe148:1033:10033:1|0|0|1033|1033|1033,1759940000000,1,1759940000000,1033,1760001980000,40aa8f5c,10033,0,1033,1760001980000,0,0,0,1760001980000|A:1033:1760001980000",
        "evict|34|1|0|1760002040000|1760002040000|0|1034:40155c28f5c28f5c:10034:4040000000000000:62040:0:1|1760002040000:42c03d71:1034:10034:1|0|0|1034|1034|1034,1759940000000,1,1759940000000,1034,1760002040000,40aae148,10034,0,1034,1760002040000,0,0,0,1760002040000|A:1034:1760002040000",
        "evict|35|1|0|1760002100000|1760002100000|0|1035:4015666666666666:10035:4040000000000000:62100:0:1|1760002100000:42c09999:1035:10035:1|0|0|1035|1035|1035,1759940000000,1,1759940000000,1035,1760002100000,40ab3333,10035,0,1035,1760002100000,0,0,0,1760002100000|A:1035:1760002100000",
        "evict|36|1|0|1760002160000|1760002160000|0|1036:401570a3d70a3d71:10036:4040000000000000:62160:0:1|1760002160000:42c0f5c3:1036:10036:1|0|0|1036|1036|1036,1759940000000,1,1759940000000,1036,1760002160000,40ab851f,10036,0,1036,1760002160000,0,0,0,1760002160000|A:1036:1760002160000",
        "evict|37|1|0|1760002220000|1760002220000|0|1037:40157ae147ae147b:10037:4040000000000000:62220:0:1|1760002220000:42c151eb:1037:10037:1|0|0|1037|1037|1037,1759940000000,1,1759940000000,1037,1760002220000,40abd70a,10037,0,1037,1760002220000,0,0,0,1760002220000|A:1037:1760002220000",
        "evict|38|1|0|1760002280000|1760002280000|0|1038:4015851eb851eb85:10038:4040000000000000:62280:0:1|1760002280000:42c1ae15:1038:10038:1|0|0|1038|1038|1038,1759940000000,1,1759940000000,1038,1760002280000,40ac28f6,10038,0,1038,1760002280000,0,0,0,1760002280000|A:1038:1760002280000",
        "evict|39|1|0|1760002340000|1760002340000|0|1039:40158f5c28f5c28f:10039:4040000000000000:62340:0:1|1760002340000:42c20a3d:1039:10039:1|0|0|1039|1039|1039,1759940000000,1,1759940000000,1039,1760002340000,40ac7ae1,10039,0,1039,1760002340000,0,0,0,1760002340000|A:1039:1760002340000",
        "evict|40|1|0|1760002400000|1760002400000|0|1040:401599999999999a:10040:4040000000000000:62400:0:1|1760002400000:42c26667:1040:10040:1|0|0|1040|1040|1040,1759940000000,1,1759940000000,1040,1760002400000,40accccd,10040,0,1040,1760002400000,0,0,0,1760002400000|A:1040:1760002400000",
        "evict|41|1|0|1760002460000|1760002460000|0|1041:4015a3d70a3d70a4:10041:4040000000000000:62460:0:1|1760002460000:42c2c28f:1041:10041:1|0|0|1041|1041|1041,1759940000000,1,1759940000000,1041,1760002460000,40ad1eb8,10041,0,1041,1760002460000,0,0,0,1760002460000|A:1041:1760002460000",
        "evict|42|1|0|1760002520000|1760002520000|0|1042:4015ae147ae147ae:10042:4040000000000000:62520:0:1|1760002520000:42c31eb8:1042:10042:1|0|0|1042|1042|1042,1759940000000,1,1759940000000,1042,1760002520000,40ad70a4,10042,0,1042,1760002520000,0,0,0,1760002520000|A:1042:1760002520000",
        "evict|43|1|0|1760002580000|1760002580000|0|1043:4015b851eb851eb8:10043:4040000000000000:62580:0:1|1760002580000:42c37ae1:1043:10043:1|0|0|1043|1043|1043,1759940000000,1,1759940000000,1043,1760002580000,40adc28f,10043,0,1043,1760002580000,0,0,0,1760002580000|A:1043:1760002580000",
        "evict|44|1|0|1760002640000|1760002640000|0|1044:4015c28f5c28f5c3:10044:4040000000000000:62640:0:1|1760002640000:42c3d70a:1044:10044:1|0|0|1044|1044|1044,1759940000000,1,1759940000000,1044,1760002640000,40ae147b,10044,0,1044,1760002640000,0,0,0,1760002640000|A:1044:1760002640000",
        "evict|45|1|0|1760002700000|1760002700000|0|1045:4015cccccccccccd:10045:4040000000000000:62700:0:1|1760002700000:42c43333:1045:10045:1|0|0|1045|1045|1045,1759940000000,1,1759940000000,1045,1760002700000,40ae6666,10045,0,1045,1760002700000,0,0,0,1760002700000|A:1045:1760002700000",
        "evict|46|1|0|1760002760000|1760002760000|0|1046:4015d70a3d70a3d7:10046:4040000000000000:62760:0:1|1760002760000:42c48f5c:1046:10046:1|0|0|1046|1046|1046,1759940000000,1,1759940000000,1046,1760002760000,40aeb852,10046,0,1046,1760002760000,0,0,0,1760002760000|A:1046:1760002760000",
        "evict|47|1|0|1760002820000|1760002820000|0|1047:4015e147ae147ae1:10047:4040000000000000:62820:0:1|1760002820000:42c4eb85:1047:10047:1|0|0|1047|1047|1047,1759940000000,1,1759940000000,1047,1760002820000,40af0a3d,10047,0,1047,1760002820000,0,0,0,1760002820000|A:1047:1760002820000",
        "evict|48|1|0|1760002880000|1760002880000|0|1048:4015eb851eb851ec:10048:4040000000000000:62880:0:1|1760002880000:42c547ae:1048:10048:1|0|0|1048|1048|1048,1759940000000,1,1759940000000,1048,1760002880000,40af5c29,10048,0,1048,1760002880000,0,0,0,1760002880000|A:1048:1760002880000",
        "evict|49|1|0|1760002940000|1760002940000|0|1049:4015f5c28f5c28f6:10049:4040000000000000:62940:0:1|1760002940000:42c5a3d6:1049:10049:1|0|0|1049|1049|1049,1759940000000,1,1759940000000,1049,1760002940000,40afae14,10049,0,1049,1760002940000,0,0,0,1760002940000|A:1049:1760002940000",
        "evict|50|1|0|1760003000000|1760003000000|0|1050:4016000000000000:10050:4040000000000000:63000:0:1|1760003000000:42c60000:1050:10050:1|0|0|1050|1050|1050,1759940000000,1,1759940000000,1050,1760003000000,40b00000,10050,0,1050,1760003000000,0,0,0,1760003000000|A:1050:1760003000000",
        "evict|51|1|0|1760003060000|1760003060000|0|1051:40160a3d70a3d70a:10051:4040000000000000:63060:0:1|1760003060000:42c65c2a:1051:10051:1|0|0|1051|1051|1051,1759940000000,1,1759940000000,1051,1760003060000,40b051ec,10051,0,1051,1760003060000,0,0,0,1760003060000|A:1051:1760003060000",
        "evict|52|1|0|1760003120000|1760003120000|0|1052:4016147ae147ae14:10052:4040000000000000:63120:0:1|1760003120000:42c6b852:1052:10052:1|0|0|1052|1052|1052,1759940000000,1,1759940000000,1052,1760003120000,40b0a3d7,10052,0,1052,1760003120000,0,0,0,1760003120000|A:1052:1760003120000",
        "evict|53|1|0|1760003180000|1760003180000|0|1053:40161eb851eb851f:10053:4040000000000000:63180:0:1|1760003180000:42c7147b:1053:10053:1|0|0|1053|1053|1053,1759940000000,1,1759940000000,1053,1760003180000,40b0f5c3,10053,0,1053,1760003180000,0,0,0,1760003180000|A:1053:1760003180000",
        "evict|54|1|0|1760003240000|1760003240000|0|1054:401628f5c28f5c29:10054:4040000000000000:63240:0:1|1760003240000:42c770a4:1054:10054:1|0|0|1054|1054|1054,1759940000000,1,1759940000000,1054,1760003240000,40b147ae,10054,0,1054,1760003240000,0,0,0,1760003240000|A:1054:1760003240000",
        "evict|55|1|0|1760003300000|1760003300000|0|1055:4016333333333333:10055:4040000000000000:63300:0:1|1760003300000:42c7cccd:1055:10055:1|0|0|1055|1055|1055,1759940000000,1,1759940000000,1055,1760003300000,40b1999a,10055,0,1055,1760003300000,0,0,0,1760003300000|A:1055:1760003300000",
        "evict|56|1|0|1760003360000|1760003360000|0|1056:40163d70a3d70a3e:10056:4040000000000000:63360:0:1|1760003360000:42c828f6:1056:10056:1|0|0|1056|1056|1056,1759940000000,1,1759940000000,1056,1760003360000,40b1eb85,10056,0,1056,1760003360000,0,0,0,1760003360000|A:1056:1760003360000",
        "evict|57|1|0|1760003420000|1760003420000|0|1057:401647ae147ae148:10057:4040000000000000:63420:0:1|1760003420000:42c8851f:1057:10057:1|0|0|1057|1057|1057,1759940000000,1,1759940000000,1057,1760003420000,40b23d71,10057,0,1057,1760003420000,0,0,0,1760003420000|A:1057:1760003420000",
        "evict|58|1|0|1760003480000|1760003480000|0|1058:401651eb851eb852:10058:4040000000000000:63480:0:1|1760003480000:42c8e148:1058:10058:1|0|0|1058|1058|1058,1759940000000,1,1759940000000,1058,1760003480000,40b28f5c,10058,0,1058,1760003480000,0,0,0,1760003480000|A:1058:1760003480000",
        "evict|59|1|0|1760003540000|1760003540000|0|1059:40165c28f5c28f5c:10059:4040000000000000:63540:0:1|1760003540000:42c93d71:1059:10059:1|0|0|1059|1059|1059,1759940000000,1,1759940000000,1059,1760003540000,40b2e148,10059,0,1059,1760003540000,0,0,0,1760003540000|A:1059:1760003540000",
        "evict|60|1|0|1760003600000|1760003600000|0|1060:4016666666666666:10060:4040000000000000:63600:0:1|1760003600000:42c99999:1060:10060:1|0|0|1060|1060|1060,1759940000000,1,1759940000000,1060,1760003600000,40b33333,10060,0,1060,1760003600000,0,0,0,1760003600000|A:1060:1760003600000",
        "evict|61|1|0|1760003660000|1760003660000|0|1061:401670a3d70a3d71:10061:4040000000000000:63660:0:1|1760003660000:42c9f5c3:1061:10061:1|0|0|1061|1061|1061,1759940000000,1,1759940000000,1061,1760003660000,40b3851f,10061,0,1061,1760003660000,0,0,0,1760003660000|A:1061:1760003660000",
        "evict|62|1|0|1760003720000|1760003720000|0|1062:40167ae147ae147b:10062:4040000000000000:63720:0:1|1760003720000:42ca51eb:1062:10062:1|0|0|1062|1062|1062,1759940000000,1,1759940000000,1062,1760003720000,40b3d70a,10062,0,1062,1760003720000,0,0,0,1760003720000|A:1062:1760003720000",
        "evict|63|1|0|1760003780000|1760003780000|0|1063:4016851eb851eb85:10063:4040000000000000:63780:0:1|1760003780000:42caae15:1063:10063:1|0|0|1063|1063|1063,1759940000000,1,1759940000000,1063,1760003780000,40b428f6,10063,0,1063,1760003780000,0,0,0,1760003780000|A:1063:1760003780000",
        "evict|64|1|0|1760003840000|1760003840000|0|1064:40168f5c28f5c28f:10064:4040000000000000:63840:0:1|1760003840000:42cb0a3d:1064:10064:1|0|0|1064|1064|1064,1759940000000,1,1759940000000,1064,1760003840000,40b47ae1,10064,0,1064,1760003840000,0,0,0,1760003840000|A:1064:1760003840000",
        "evict|65|1|0|1760003900000|1760003900000|0|1065:401699999999999a:10065:4040000000000000:63900:0:1|1760003900000:42cb6667:1065:10065:1|0|0|1065|1065|1065,1759940000000,1,1759940000000,1065,1760003900000,40b4cccd,10065,0,1065,1760003900000,0,0,0,1760003900000|A:1065:1760003900000",
        "evict|66|1|0|1760003960000|1760003960000|0|1066:4016a3d70a3d70a4:10066:4040000000000000:63960:0:1|1760003960000:42cbc28f:1066:10066:1|0|0|1066|1066|1066,1759940000000,1,1759940000000,1066,1760003960000,40b51eb8,10066,0,1066,1760003960000,0,0,0,1760003960000|A:1066:1760003960000",
        "evict|67|1|0|1760004020000|1760004020000|0|1067:4016ae147ae147ae:10067:4040000000000000:64020:0:1|1760004020000:42cc1eb8:1067:10067:1|0|0|1067|1067|1067,1759940000000,1,1759940000000,1067,1760004020000,40b570a4,10067,0,1067,1760004020000,0,0,0,1760004020000|A:1067:1760004020000",
        "evict|68|1|0|1760004080000|1760004080000|0|1068:4016b851eb851eb8:10068:4040000000000000:64080:0:1|1760004080000:42cc7ae1:1068:10068:1|0|0|1068|1068|1068,1759940000000,1,1759940000000,1068,1760004080000,40b5c28f,10068,0,1068,1760004080000,0,0,0,1760004080000|A:1068:1760004080000",
        "evict|69|1|0|1760004140000|1760004140000|0|1069:4016c28f5c28f5c3:10069:4040000000000000:64140:0:1|1760004140000:42ccd70a:1069:10069:1|0|0|1069|1069|1069,1759940000000,1,1759940000000,1069,1760004140000,40b6147b,10069,0,1069,1760004140000,0,0,0,1760004140000|A:1069:1760004140000",
        "evict|70|1|0|1760004260000|1760004260000|0|1069:4016c28f5c28f5c3:10069:4040000000000000:64140:0:1|1760004140000:42ccd70a:1069:10069:1|0|0|1069|1069|1069,1759940000000,1,1759940000000,1069,1760004140000,40b6147b,10069,0,1069,1760004140000,0,0,0,1760004260000|A:1069:1760004140000",
        "evict|71|1|0|1760004265000|1760004265000|0|1000:4014000000000000:10000:4040000000000000:60000:0:1|1760000000000:42b40000:1000:10000:0|0|0|1000|1000|1069,1759940000000,1,1759940000000,1069,1760004140000,40b6147b,10069,0,1069,1760004140000,0,0,0,1760004265000|A:1000:1760000000000",
        "warmup|0|1|1|1759998500000|1759998500000|0|5:4014000000000000:10000:4040000000000000:300:0:1||0|0|5|5|-1,1759998200000,1,0,-1,0,00000000,0,0,-1,0,0,0,0,1759998500000|R:5:warmup",
        "warmup|1|1|1|1759999700000|1759999700000|0|25:4014000000000000:10020:4040000000000000:1500:0:1|1759999700000:42b40000:25:10020:1|0|0|25|25|25,1759998200000,1,1759998200000,25,1759999700000,40a00000,10020,0,25,1759999700000,0,0,1,1759999700000|A:25:1759999700000"
    ]
}

// MARK: - phone clock steps

private extension OttaiClockStepReanchor {
    /// The step the anchor moves by, or nil while it stays.
    mutating func moves(_ dataNo: Int, _ lastDataNo: Int, _ receivedAtMs: Int64, _ startMs: Int64, _ offsetMs: Int64) -> Int64? {
        guard let step = offer(
            dataNo: dataNo, lastDataNo: lastDataNo, receivedAtMs: receivedAtMs, anchorStartMs: startMs, clockOffsetMs: offsetMs
        ), step.confirmed else { return nil }
        return step.stepMs
    }
}

/// JugglucoNG `OttaiClockStepTests`: when the stream anchor moves after a phone clock step.
final class OttaiClockStepTests: XCTestCase {

    private let minute: Int64 = 60_000
    private let start: Int64 = 1_793_227_980_000
    /// Wall clock minus the monotonic clock while the anchor is on the wall clock.
    private let offset: Int64 = 1_793_000_000_000

    private func arrival(_ dataNo: Int, step: Int64 = 0) -> Int64 {
        return start + Int64(dataNo) * minute + 5_000 + step
    }

    private func anchored() -> OttaiClockStepReanchor {
        var reanchor = OttaiClockStepReanchor()
        reanchor.noteAnchorClock(offset)
        return reanchor
    }

    func testAMarkInsideTheFreshWindowIsKept() {
        let now = arrival(30)
        XCTAssertEqual(OttaiClockStep.markBaseline(receivedAtMs: now, markMs: now + 60_000), now + 60_000)
        XCTAssertEqual(OttaiClockStep.markBaseline(receivedAtMs: now, markMs: now - 600_000), now - 600_000)
    }

    func testAMarkAStepBackLeftInTheFutureCountsAsNone() {
        let now = arrival(30)
        XCTAssertEqual(OttaiClockStep.markBaseline(receivedAtMs: now, markMs: now + 3_600_000), 0)
        XCTAssertEqual(OttaiClockStep.markBaseline(receivedAtMs: now, markMs: now + 181_000), 0)
    }

    func testTwoAdvancingCountersAfterAStepMoveTheAnchor() {
        for step: Int64 in [3_600_000, -3_600_000] {
            var reanchor = anchored()
            XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
            XCTAssertEqual(reanchor.moves(32, 31, arrival(32, step: step), start, offset + step), step)
        }
    }

    func testRecordsOnTheAnchorNeverMoveIt() {
        var reanchor = anchored()
        for n in 31...40 { XCTAssertNil(reanchor.moves(n, n - 1, arrival(n), start, offset)) }
    }

    func testASingleCorruptCounterCannotMoveTheAnchor() {
        var reanchor = anchored()
        XCTAssertNil(reanchor.moves(90, 30, arrival(31), start, offset))
        XCTAssertNil(reanchor.moves(32, 31, arrival(32), start, offset))
        XCTAssertNil(reanchor.moves(33, 32, arrival(33), start, offset))
    }

    func testACorruptCounterAfterAStepDoesNotAgreeWithAGenuineOne() {
        var reanchor = anchored()
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(34, 31, arrival(32, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(33, 32, arrival(33, step: step), start, offset + step))
        XCTAssertEqual(reanchor.moves(34, 33, arrival(34, step: step), start, offset + step), step)
    }

    func testAReReadCounterDoesNotCorroborate() {
        var reanchor = anchored()
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(31, 31, arrival(31, step: step) + 8_000, start, offset + step))
        XCTAssertEqual(reanchor.moves(32, 31, arrival(32, step: step), start, offset + step), step)
    }

    func testRecordsDeliveredLateInOneBurstDoNotMoveTheAnchor() {
        var reanchor = anchored()
        let late = arrival(31) + 5 * minute
        XCTAssertNil(reanchor.moves(31, 30, late, start, offset))
        XCTAssertNil(reanchor.moves(32, 31, late + 5, start, offset))
        var stepped = anchored()
        XCTAssertNil(stepped.moves(31, 30, late, start, offset + 5 * minute))
        XCTAssertEqual(stepped.moves(32, 31, late + 5, start, offset + 5 * minute), 5 * minute)
    }

    func testWithoutTheClockTheAnchorWasSetOnAStepIsNotTaken() {
        let step: Int64 = 3_600_000
        var reanchor = OttaiClockStepReanchor()
        XCTAssertNil(reanchor.moves(31, 30, arrival(31), start, offset))
        XCTAssertNil(reanchor.moves(32, 31, arrival(32, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(33, 32, arrival(33, step: step), start, offset + step))
    }

    func testAStepInsideTheFreshWindowIsStillMeasuredLater() {
        var reanchor = anchored()
        let step: Int64 = 150_000
        XCTAssertNil(reanchor.moves(31, 30, start + 31 * minute + 4_000 + step, start, offset + step))
        XCTAssertNil(reanchor.moves(32, 31, start + 32 * minute + 40_000 + step, start, offset + step))
        XCTAssertEqual(reanchor.moves(33, 32, start + 33 * minute + 40_000 + step, start, offset + step), step)
    }

    func testACorruptCounterOnTheOldAnchorDoesNotHideAStep() {
        var reanchor = anchored()
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(92, 31, arrival(32, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(33, 32, arrival(33, step: step), start, offset + step))
        XCTAssertEqual(reanchor.moves(34, 33, arrival(34, step: step), start, offset + step), step)
    }

    func testNetworkTimeNudgesAreFollowedSoALateBurstStaysLate() {
        var reanchor = anchored()
        for k in 1...5 {
            XCTAssertNil(reanchor.moves(30 + k, 29 + k, arrival(30 + k), start, offset + Int64(k) * 10_000))
        }
        let late = arrival(36) + 260_000
        XCTAssertNil(reanchor.moves(36, 35, late, start, offset + 50_000))
        XCTAssertNil(reanchor.moves(37, 36, late + 5, start, offset + 50_000))
    }

    func testAStalledBurstAfterAStepInsideTheWindowGivesTheStepAlone() {
        var reanchor = anchored()
        let step: Int64 = 40_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        let stalled = start + 32 * minute + 250_000
        XCTAssertNil(reanchor.moves(32, 31, stalled, start, offset + step))
        XCTAssertEqual(reanchor.moves(33, 32, stalled + 5, start, offset + step), step)
    }

    func testNudgesAreStillFollowedAfterAChangeThatStayedOnTheAnchor() {
        var reanchor = anchored()
        let change: Int64 = 40_000
        for k in 0...40 {
            XCTAssertNil(reanchor.moves(31 + k, 30 + k, arrival(31 + k, step: change), start, offset + change + Int64(k) * 5_000))
        }
        let step: Int64 = 3_600_000
        let now = offset + change + 200_000 + step
        XCTAssertNil(reanchor.moves(72, 71, arrival(72, step: change + step), start, now))
        XCTAssertEqual(reanchor.moves(73, 72, arrival(73, step: change + step), start, now), change + step)
    }

    func testTheFirstRecordOffByAStepIsReportedButOnlyTheSecondMovesTheAnchor() {
        var reanchor = anchored()
        let step: Int64 = -3_600_000
        let first = reanchor.offer(dataNo: 31, lastDataNo: 30, receivedAtMs: arrival(31, step: step), anchorStartMs: start, clockOffsetMs: offset + step)
        XCTAssertEqual(first?.stepMs, step)
        XCTAssertEqual(first?.confirmed, false)
        let second = reanchor.offer(dataNo: 32, lastDataNo: 31, receivedAtMs: arrival(32, step: step), anchorStartMs: start, clockOffsetMs: offset + step)
        XCTAssertEqual(second?.confirmed, true)
        var other = anchored()
        XCTAssertNil(other.offer(dataNo: 31, lastDataNo: 30, receivedAtMs: arrival(31) + 5 * minute, anchorStartMs: start, clockOffsetMs: offset))
    }

    func testASlowSensorClockDoesNotHideALaterStep() {
        var reanchor = anchored()
        for k in 0...40 {
            XCTAssertNil(reanchor.moves(31 + k, 30 + k, arrival(31 + k) + Int64(k) * 2_000, start, offset))
        }
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(72, 71, arrival(72, step: step) + 82_000, start, offset + step))
        XCTAssertEqual(reanchor.moves(73, 72, arrival(73, step: step) + 84_000, start, offset + step), step)
    }

    func testACounterOneAheadOnTheSecondRecordStillMovesTheAnchorByTheStep() {
        var reanchor = anchored()
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        XCTAssertEqual(reanchor.moves(33, 31, arrival(32, step: step), start, offset + step), step)
    }

    func testCountersThatJumpAheadTogetherWithoutAClockStepDoNotMoveTheAnchor() {
        var reanchor = anchored()
        XCTAssertNil(reanchor.moves(91, 30, arrival(31), start, offset))
        XCTAssertNil(reanchor.moves(92, 91, arrival(32), start, offset))
    }

    func testACandidateExpiresAcrossAGapAndAnOnTimeRecordDropsIt() {
        var reanchor = anchored()
        let step: Int64 = 3_600_000
        XCTAssertNil(reanchor.moves(31, 30, arrival(31, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(35, 31, arrival(35, step: step), start, offset + step))
        XCTAssertNil(reanchor.moves(36, 35, arrival(36), start, offset))
        XCTAssertNil(reanchor.moves(37, 36, arrival(37, step: step), start, offset + step))
        XCTAssertEqual(reanchor.moves(38, 37, arrival(38, step: step), start, offset + step), step)
    }
}

/// JugglucoNG `OttaiClockStepManagerTests` run against the pipeline, then the anchor this fork keeps across
/// restarts. A reading the Kotlin original publishes or stores live is a fresh one here; a record it reads back
/// from history is asked for again (`refetch`).
final class OttaiClockStepPipelineTests: XCTestCase {

    private let start: Int64 = 1_793_223_480_000
    private let minute: Int64 = 60_000
    private var pipeline = OttaiPipeline()

    override func setUp() {
        super.setUp()
        pipeline = OttaiPipeline(activeTimeMs: start)
    }

    /// Wall clock minus the monotonic clock before any step.
    private var clock: Int64 { return start - minute }

    private func reading(_ dataNo: Int) -> OttaiReading {
        let record = OttaiRecord(
            dataNo: dataNo, voltage: 0, runtimeSec: dataNo * 60, rawCurrent: 13_411, temperatureC: 33.8,
            recordBytes: [UInt8](repeating: 0, count: 12)
        )
        return OttaiReading(
            record: record, adjustGlucose: 7.2, monitorTimeMs: start + Int64(dataNo) * minute, valid: true, formulaFailed: false
        )
    }

    /// When record `dataNo` arrives `lag` after its time on a clock stepped by `step`.
    private func at(_ dataNo: Int, step: Int64 = 0, lag: Int64 = 4_000) -> Int64 {
        return start + Int64(dataNo) * minute + lag + step
    }

    /// `step`: how far the wall clock was stepped; the monotonic clock keeps pace with it otherwise.
    @discardableResult
    private func emit(_ dataNo: Int, _ arrival: Int64, step: Int64 = 0, notify: Bool = false) -> OttaiFrameResult {
        return pipeline.processFrame(
            [reading(dataNo)], live: true, notify: notify, receivedAtMs: arrival, nowMs: arrival, clockOffsetMs: clock + step
        )
    }

    /// A history frame of one record.
    @discardableResult
    private func history(_ dataNo: Int) -> OttaiFrameResult {
        let now = start + Int64(dataNo + 1) * minute
        return pipeline.processFrame([reading(dataNo)], live: false, notify: false, receivedAtMs: now, nowMs: now)
    }

    /// A reliable anchor at `startMs`, confirmed by the on-time record `lastDataNo` on the clock stepped by `step`.
    private func anchor(lastDataNo: Int, startMs: Int64? = nil, step: Int64 = 0, activeTimeMs: Int64? = nil) {
        let anchorStart = startMs ?? start
        restore(lastDataNo: lastDataNo - 1, startMs: anchorStart, activeTimeMs: activeTimeMs)
        emit(lastDataNo, anchorStart + Int64(lastDataNo) * minute + 4_000, step: step)
    }

    /// The pipeline as a restart finds it: a persisted anchor nobody has checked against the clock.
    private func restore(lastDataNo: Int, startMs: Int64, activeTimeMs: Int64? = nil) {
        pipeline = OttaiPipeline(
            persisted: OttaiPersistedPipeline(lastDataNo: lastDataNo, streamStartMs: startMs, streamStartReliable: true),
            activeTimeMs: activeTimeMs ?? start
        )
    }

    private func isFresh(_ result: OttaiFrameResult) -> Bool { return result.emitted.first?.fresh ?? false }

    func testLiveResumesAfterAForwardStepOnceTwoCountersAgree() {
        anchor(lastDataNo: 100)
        let step: Int64 = 3_600_000
        XCTAssertFalse(isFresh(emit(101, at(101, step: step), step: step)))
        XCTAssertEqual(pipeline.streamStartMs, start)
        let second = emit(102, at(102, step: step), step: step)
        XCTAssertEqual(second.emitted.first?.sampleMs, start + 102 * minute + step)
        XCTAssertTrue(isFresh(second))
        XCTAssertTrue(second.anchorMoved)
        XCTAssertEqual(pipeline.streamStartMs, start + step)
        // history waits until two notifications show the moved anchor carries no lag
        XCTAssertEqual(history(100).emitted, [])
        XCTAssertNil(emit(103, at(103, step: step), step: step, notify: true).refetch)
        XCTAssertEqual(emit(104, at(104, step: step), step: step, notify: true).refetch, 100..<102)
        XCTAssertEqual(history(100).emitted.first?.sampleMs, start + step + 100 * minute)
        // the probation over, the next notification sets the anchor's phase at its arrival
        emit(105, at(105, step: step), step: step, notify: true)
        XCTAssertEqual(history(100).emitted.first?.sampleMs, start + step + 4_000 + 100 * minute)
    }

    func testHistoryAfterAStepFromALateLiveSeedWaitsForTheArrivalCorrection() {
        let trueStart = start - 2_880 * minute + 30_000
        anchor(lastDataNo: 2_800, startMs: trueStart + 45_000, activeTimeMs: 0)
        let step: Int64 = 3_600_000
        emit(2_801, trueStart + 2_801 * minute + 4_000 + step, step: step, notify: true)
        emit(2_803, trueStart + 2_803 * minute + 4_000 + step, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, trueStart + step + 45_000)
        XCTAssertEqual(history(2_802).emitted, [])
        XCTAssertEqual(pipeline.activeTimeMs, 0)
        emit(2_804, trueStart + 2_804 * minute + 4_000 + step, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, trueStart + step + 4_000)
        XCTAssertEqual(pipeline.activeTimeMs, trueStart + step + 4_000)
        XCTAssertEqual(emit(2_805, trueStart + 2_805 * minute + 4_000 + step, step: step, notify: true).refetch, 2_801..<2_803)
        XCTAssertEqual(history(2_802).emitted.first?.sampleMs, trueStart + step + 4_000 + 2_802 * minute)
    }

    func testAForwardStepInsideWarmupPublishesTheFirstRecordPastIt() {
        anchor(lastDataNo: 3)
        let step: Int64 = 3_600_000
        for n in 4...9 { XCTAssertEqual(emit(n, at(n, step: step), step: step).emitted, []) }
        XCTAssertTrue(isFresh(emit(10, at(10, step: step), step: step)))
        XCTAssertEqual(pipeline.streamStartMs, start + step)
    }

    func testLiveIsPublishedAgainRightAfterABackwardStep() {
        anchor(lastDataNo: 100)
        XCTAssertTrue(isFresh(emit(101, at(101))))
        let step: Int64 = -3_600_000
        let first = emit(102, at(102, step: step), step: step)
        XCTAssertEqual(first.emitted.first?.sampleMs, start + 102 * minute + step)
        XCTAssertTrue(isFresh(first))
        emit(103, at(103, step: step), step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step)
    }

    func testAForwardStepInsideWarmupDoesNotSkipIt() {
        anchor(lastDataNo: 3)
        let step: Int64 = 3_600_000
        XCTAssertEqual(emit(4, at(4, step: step), step: step).emitted, [])
        XCTAssertEqual(emit(5, at(5, step: step), step: step).emitted, [])
        XCTAssertEqual(pipeline.streamStartMs, start)
        XCTAssertEqual(history(6).emitted, [])
        XCTAssertEqual(emit(9, at(9, step: step), step: step).emitted, [])
        XCTAssertTrue(isFresh(emit(10, at(10, step: step), step: step)))
        XCTAssertEqual(pipeline.streamStartMs, start + step)
    }

    func testWarmupHoldsThroughARestartAfterAStep() {
        for step: Int64 in [3_600_000, -3_600_000] {
            anchor(lastDataNo: 3)
            emit(4, at(4, step: step), step: step)
            emit(5, at(5, step: step), step: step)
            pipeline = OttaiPipeline(persisted: pipeline.persisted, activeTimeMs: start)
            XCTAssertEqual(emit(6, at(6, step: step), step: step).emitted, [])
            for n in 0...9 { XCTAssertEqual(history(n).emitted, [], "replayed \(n)") }
            XCTAssertEqual(emit(7, at(7, step: step), step: step).emitted, [])
            XCTAssertTrue(isFresh(emit(10, at(10, step: step), step: step)), "step \(step)")
        }
    }

    func testAStartFromTheCloudIsNotMovedByTheCorrectionOfAWrongClock() {
        let behind: Int64 = 30 * 24 * 60 * minute
        anchor(lastDataNo: 2_880, startMs: start - behind, step: -behind)
        XCTAssertFalse(isFresh(emit(2_881, at(2_881))))
        let resumed = emit(2_882, at(2_882))
        XCTAssertEqual(resumed.emitted.first?.sampleMs, start + 2_882 * minute)
        XCTAssertTrue(isFresh(resumed))
    }

    func testAStepRightAfterTheAnchorIsSeededIsStillMeasured() {
        emit(100, at(100))
        XCTAssertEqual(pipeline.streamStartMs, start)
        let step: Int64 = 3_600_000
        emit(101, at(101, step: step), step: step)
        let arrival = at(102, step: step)
        XCTAssertTrue(isFresh(emit(102, arrival, step: step)))
        XCTAssertEqual(pipeline.streamStartMs, arrival - 102 * minute)
    }

    func testAStalledBurstAfterASmallStepMovesTheAnchorByTheStepAlone() {
        anchor(lastDataNo: 100)
        let step: Int64 = 40_000
        emit(101, at(101, step: step), step: step)
        let stalled = start + 102 * minute + 250_000
        emit(102, stalled, step: step)
        let late = emit(103, stalled + 5, step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step)
        XCTAssertEqual(late.emitted.first?.sampleMs, start + 103 * minute + step)
        emit(107, at(107, step: step), step: step)
        let again = start + 108 * minute + 245_000 + step
        emit(108, again, step: step)
        emit(109, again + 5, step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step)
        let second = step + 3_600_000
        emit(113, at(113, step: second), step: second)
        emit(114, at(114, step: second), step: second)
        XCTAssertEqual(pipeline.streamStartMs, start + second)
    }

    func testRecordsDeliveredLateInOneBurstKeepTheirAnchorDates() {
        anchor(lastDataNo: 100)
        let late = start + 106 * minute + 4_000
        XCTAssertEqual(emit(101, late).refetch, 101..<102)
        let second = emit(102, late + 5)
        XCTAssertEqual(pipeline.streamStartMs, start)
        XCTAssertEqual(second.emitted.first?.sampleMs, start + 102 * minute)
        XCTAssertFalse(isFresh(second))
        XCTAssertEqual(second.refetch, 102..<103)
    }

    func testTheNewestFrameOfABurstAfterAStepBackIsPublished() {
        anchor(lastDataNo: 100)
        emit(101, at(101))
        let step: Int64 = -3_600_000
        let burst = start + 102 * minute + 70_000 + step
        XCTAssertEqual(emit(102, burst, step: step).emitted.first?.sampleMs, start + 102 * minute + step)
        let newest = emit(103, burst + 5, step: step)
        XCTAssertEqual(newest.emitted.first?.sampleMs, start + 103 * minute + step)
        XCTAssertTrue(isFresh(newest))
        XCTAssertEqual(pipeline.streamStartMs, start + step)
    }

    func testAStepAfterTheArrivalCorrectionIsMeasuredFromTheCorrectedAnchor() {
        emit(100, at(100))
        XCTAssertEqual(pipeline.streamStartMs, start)
        let back: Int64 = -62_000
        emit(101, at(101, step: back), step: back)
        emit(102, at(102, step: back), step: back)
        XCTAssertEqual(pipeline.streamStartMs, start - 58_000)
        let step = back + 3_600_000
        emit(103, at(103, step: step, lag: 9_000), step: step)
        XCTAssertTrue(isFresh(emit(104, at(104, step: step, lag: 9_000), step: step)))
        XCTAssertEqual(pipeline.streamStartMs, start - 58_000 + 3_600_000)
    }

    func testAStepAfterAnAnchorFromTheSensorClockIsMeasuredFromWhereTheAnchorDatedIt() {
        emit(100, at(100, lag: 100_000))
        XCTAssertEqual(pipeline.streamStartMs, start)
        let fixed: Int64 = -96_000
        emit(101, at(101), step: fixed)
        let step = fixed + 3_600_000
        emit(102, at(102, step: 3_600_000), step: step)
        let arrival = at(103, step: 3_600_000)
        XCTAssertTrue(isFresh(emit(103, arrival, step: step)))
        XCTAssertEqual(pipeline.streamStartMs, arrival - 103 * minute)
    }

    func testHistoryAfterAStepFromALateSeedWaitsForTheArrivalCorrection() {
        emit(100, at(100, lag: 64_000))
        emit(101, at(101))
        let step: Int64 = 3_600_000
        emit(102, at(102, step: step), step: step)
        emit(103, at(103, step: step), step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 64_000)
        XCTAssertEqual(history(90).emitted, [])
        emit(104, at(104, step: step), step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 4_000)
        XCTAssertEqual(history(90).emitted, [])
        emit(105, at(105, step: step), step: step, notify: true)
        XCTAssertEqual(history(90).emitted.first?.sampleMs, start + step + 4_000 + 90 * minute)
    }

    func testHistoryAfterAStepFromASeedOnAWrongClockWaitsOnlyForTwoNotifications() {
        emit(100, at(100, lag: 100_000))
        emit(101, at(101), step: -96_000)
        let step: Int64 = 3_504_000
        emit(102, at(102, step: 3_600_000), step: step)
        let arrival = at(103, step: 3_600_000)
        emit(103, arrival, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 103 * minute)
        emit(103, arrival + 30, step: step, notify: true)
        XCTAssertEqual(history(90).emitted, [])
        emit(104, at(104, step: 3_600_000), step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 103 * minute)
        XCTAssertNotEqual(history(90).emitted, [])
    }

    func testAReReadALatePollOrANotificationAfterAGapDoNotEndTheProbation() {
        emit(100, at(100, lag: 64_000))
        emit(101, at(101))
        let step: Int64 = 3_600_000
        emit(102, at(102, step: step), step: step)
        let confirming = at(103, step: step)
        emit(103, confirming, step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 64_000)
        XCTAssertEqual(history(90).emitted, [])
        emit(103, confirming + 30, step: step, notify: true)
        emit(104, at(104, step: step, lag: 70_000), step: step)
        emit(108, at(108, step: step), step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 64_000)
        XCTAssertEqual(history(90).emitted, [])
        emit(109, at(109, step: step), step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 4_000)
        XCTAssertEqual(history(90).emitted, [])
        emit(110, at(110, step: step), step: step, notify: true)
        XCTAssertNotEqual(history(90).emitted, [])
    }

    func testAProbationWithoutNotificationsLapsesAfterTenFrames() {
        emit(100, at(100, lag: 64_000))
        emit(101, at(101))
        let step: Int64 = 3_600_000
        emit(102, at(102, step: step), step: step)
        emit(103, at(103, step: step), step: step)
        for n in 104...111 { emit(n, at(n, step: step, lag: 70_000), step: step) }
        XCTAssertEqual(history(90).emitted, [])
        emit(112, at(112, step: step, lag: 70_000), step: step)
        XCTAssertNotEqual(history(90).emitted, [])
    }

    func testAStalledBurstAfterALateSeedAndAStepEndsOnTheOnTimeRecords() {
        emit(100, at(100, lag: 55_000))
        XCTAssertEqual(pipeline.streamStartMs, start)
        emit(101, at(101))
        let step: Int64 = 3_600_000
        let burst = start + 102 * minute + 160_000 + step
        emit(102, burst, step: step)
        emit(103, burst + 5, step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 55_000)
        emit(105, at(105, step: step), step: step)
        let arrival = at(106, step: step)
        XCTAssertTrue(isFresh(emit(106, arrival, step: step)))
        XCTAssertEqual(pipeline.streamStartMs, arrival - 106 * minute)
    }

    func testAConfirmingFrameStalledPastTheWindowDoesNotKeepTheSeedLag() {
        emit(100, at(100, lag: 110_000))
        let step: Int64 = 3_600_000
        let burst = start + 101 * minute + 300_000 + step
        emit(101, burst, step: step)
        XCTAssertFalse(isFresh(emit(102, burst + 5, step: step)))
        XCTAssertEqual(pipeline.streamStartMs, start + step + 110_000)
        emit(107, at(107, step: step), step: step)
        let arrival = at(108, step: step)
        emit(108, arrival, step: step)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 108 * minute)
    }

    func testFinishingTheHistoryWaitCannotMakeStaleLiveDataCurrent() {
        emit(100, at(100, lag: 110_000))
        let step: Int64 = 3_600_000
        for n in 101...103 { emit(n, at(n, step: step, lag: 120_000), step: step, notify: true) }
        XCTAssertNotEqual(history(90).emitted, [])
        XCTAssertFalse(isFresh(emit(104, at(104, step: step, lag: 240_000), step: step)))
    }

    func testAConfirmingFrameStalledLessThanTheSeedLagDoesNotKeepIt() {
        emit(100, at(100, lag: 110_000))
        let step: Int64 = 3_600_000
        let burst = start + 101 * minute + 190_000 + step
        emit(101, burst, step: step)
        emit(102, burst + 5, step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 110_000)
        emit(105, at(105, step: step), step: step)
        let arrival = at(106, step: step)
        emit(106, arrival, step: step)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 106 * minute)
    }

    func testAFrameStalledOnTheProbationDoesNotNarrowTheCorrection() {
        emit(100, at(100, lag: 110_000))
        let nudge: Int64 = -30_000
        emit(102, at(102, step: nudge), step: nudge)
        let step = nudge + 3_600_000
        emit(103, at(103, step: step), step: step)
        emit(104, at(104, step: step), step: step)
        emit(105, at(105, step: step, lag: 210_000), step: step)
        emit(109, at(109, step: step), step: step)
        let arrival = at(110, step: step)
        emit(110, arrival, step: step)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 110 * minute)
    }

    func testANotificationStalledOnTheProbationSetsNoPhase() {
        emit(100, at(100, lag: 80_000))
        let step: Int64 = 3_600_000
        emit(102, at(102, step: step), step: step)
        emit(103, at(103, step: step), step: step)
        emit(104, at(104, step: step, lag: 75_000), step: step, notify: true)
        emit(106, at(106, step: step), step: step, notify: true)
        let arrival = at(107, step: step)
        emit(107, arrival, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 107 * minute)
    }

    func testTwoNotificationsOfOneStalledBurstDoNotEndTheProbation() {
        // an anchor 45 s late whose phase a notification has already set
        restore(lastDataNo: 99, startMs: start + 45_000)
        emit(100, start + 45_000 + 100 * minute, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + 45_000)
        let step: Int64 = 3_600_000
        emit(101, at(101, step: step), step: step, notify: true)
        emit(102, at(102, step: step), step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 45_000)
        let burst = start + 103 * minute + 110_000 + step
        emit(103, burst, step: step, notify: true)
        emit(104, burst + 5, step: step, notify: true)
        XCTAssertEqual(history(90).emitted, [])
        emit(106, at(106, step: step), step: step, notify: true)
        let arrival = at(107, step: step)
        emit(107, arrival, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 107 * minute)
        XCTAssertNotEqual(history(90).emitted, [])
    }

    func testALateNotificationThatConfirmsAStepDoesNotSetTheMovedAnchorsPhase() {
        emit(100, at(100, lag: 110_000))
        let step: Int64 = 3_600_000
        let burst = start + 101 * minute + 175_000 + step
        emit(101, burst, step: step, notify: true)
        emit(102, burst + 5, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 110_000)
        emit(105, at(105, step: step), step: step, notify: true)
        let arrival = at(106, step: step)
        emit(106, arrival, step: step, notify: true)
        XCTAssertEqual(pipeline.streamStartMs, arrival - 106 * minute)
    }

    func testAFirstFrameStalledPastTheWindowAfterAStepBackIsNotPublishedAsCurrent() {
        anchor(lastDataNo: 100)
        emit(101, at(101))
        let step: Int64 = -3_600_000
        let burst = start + 102 * minute + 200_000 + step
        let stale = emit(102, burst, step: step)
        XCTAssertEqual(stale.emitted.first?.sampleMs, start + 102 * minute + step)
        XCTAssertFalse(isFresh(stale))
        let newest = emit(103, burst + 5, step: step)
        XCTAssertEqual(newest.emitted.first?.sampleMs, start + 103 * minute + step)
        XCTAssertTrue(isFresh(newest))
    }

    func testACounterOneAheadThatEndsTheArrivalCorrectionDoesNotDateALaterStepEarly() {
        emit(100, at(100))
        let back: Int64 = -62_000
        emit(101, at(101, step: back), step: back)
        emit(103, at(102, step: back), step: back)
        XCTAssertEqual(pipeline.streamStartMs, start - 58_000)
        let step = back + 3_600_000
        emit(104, at(104, step: step), step: step)
        emit(105, at(105, step: step), step: step)
        XCTAssertEqual(pipeline.streamStartMs, start - 58_000 + 3_600_000)
    }

    func testAStalledBurstAfterALatePollSeedWithNoStepDoesNotMoveTheAnchor() {
        emit(100, at(100, lag: 100_000))
        XCTAssertEqual(pipeline.streamStartMs, start)
        emit(102, at(102))
        let stalled = start + 103 * minute + 250_000
        emit(103, stalled)
        emit(104, stalled + 5)
        XCTAssertEqual(pipeline.streamStartMs, start)
    }

    func testASeedPolledLateIsTakenBackAfterAStepOnceRecordsComeOnTime() {
        emit(100, at(100, lag: 110_000))
        XCTAssertEqual(pipeline.streamStartMs, start)
        emit(102, at(102))
        let step: Int64 = 3_600_000
        emit(103, at(103, step: step), step: step)
        emit(104, at(104, step: step), step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 110_000)
        emit(105, at(105, step: step), step: step)
        emit(106, at(106, step: step), step: step)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 4_000)
        XCTAssertFalse(isFresh(emit(107, at(107, step: step, lag: 200_000), step: step)))
    }

    // MARK: the anchor kept across restarts

    func testARestoredAnchorIsConfirmedByAnOnTimeRecordAndHistoryWaitsForIt() {
        restore(lastDataNo: 100, startMs: start)
        XCTAssertEqual(history(90).emitted, [])
        let live = emit(101, at(101))
        XCTAssertEqual(live.emitted.first?.sampleMs, start + 101 * minute)
        XCTAssertFalse(live.anchorMoved)
        XCTAssertEqual(live.refetch, 90..<91)
        XCTAssertEqual(history(90).emitted.first?.sampleMs, start + 90 * minute)
    }

    func testARestoredAnchorTheClockHasLeftIsDroppedOnceTwoRecordsAgree() {
        restore(lastDataNo: 100, startMs: start)
        let step: Int64 = 3_600_000
        XCTAssertEqual(history(90).emitted, [])
        XCTAssertEqual(emit(101, at(101, step: step), step: step).emitted, [])
        XCTAssertEqual(pipeline.streamStartMs, start)
        XCTAssertEqual(pipeline.lastDataNo, 100)
        let second = emit(102, at(102, step: step), step: step)
        XCTAssertTrue(second.anchorMoved)
        XCTAssertEqual(pipeline.streamStartMs, start + step + 4_000)
        XCTAssertTrue(isFresh(second))
        XCTAssertEqual(second.refetch, 90..<91)
    }

    func testACorruptCounterOrABurstDoesNotDropARestoredAnchor() {
        restore(lastDataNo: 100, startMs: start)
        XCTAssertEqual(emit(190, at(101)).emitted, [])
        XCTAssertTrue(isFresh(emit(102, at(102))))
        XCTAssertEqual(pipeline.streamStartMs, start)

        restore(lastDataNo: 100, startMs: start)
        let late = start + 106 * minute + 4_000
        XCTAssertEqual(emit(101, late).emitted, [])
        XCTAssertEqual(emit(102, late + 5).emitted, [])
        XCTAssertTrue(isFresh(emit(107, at(107))))
        XCTAssertEqual(pipeline.streamStartMs, start)
    }
}

// MARK: - stale session key (Glucy `OttaiLiveSessionKeyMonitorTests`, and the ceiling's coherence)

final class OttaiSessionKeyMonitorTests: XCTestCase {

    private let minute: Int64 = 60_000
    private let t0: Int64 = 1_797_860_000_000

    func testTheFieldTraceOfAWrongKeyIsHeldAndTriggersRecovery() {
        var monitor = OttaiSessionKeyMonitor()
        XCTAssertEqual(monitor.observe(latestDataNo: 300, nowMs: t0), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 301, nowMs: t0 + minute), .coherent)

        // the dataNo values of Glucy's field trace after another app re-keyed the sensor
        let trace = [51842, 9483, 39054]
        XCTAssertEqual(monitor.observe(latestDataNo: trace[0], nowMs: t0 + 2 * minute), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: trace[1], nowMs: t0 + 3 * minute), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: trace[2], nowMs: t0 + 4 * minute), .staleSessionKey)

        XCTAssertFalse(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 51841, currentDataNo: 9482, live: true))
        XCTAssertFalse(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 9482, currentDataNo: 39053, live: true))
        XCTAssertFalse(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 39053, currentDataNo: 17465, live: true))
    }

    func testFramesDecryptedWithARotatedKeyAreCaughtBeforeEmitting() throws {
        let oldKey = "0123456789abcdef0123456789abcdef"
        let rotatedKey = "fedcba9876543210fedcba9876543210"
        let version = "E1.2.3(V1.7.SH2542.1)"
        var monitor = OttaiSessionKeyMonitor()

        func nineByteNotify(_ dataNo: Int) -> [UInt8] {
            var payload = [UInt8](repeating: 0, count: 32)
            payload[4] = UInt8(dataNo & 0xFF)
            payload[5] = UInt8((dataNo >> 8) & 0xFF)
            payload[6] = 0xFF
            payload[7] = 0xFF
            // a 9 byte record: current 15391, voltage 0x47, 33.50 °C
            payload[8] = 0x1F
            payload[9] = 0x3C
            payload[14] = 0x47
            payload[15] = 0x16
            payload[16] = 0x0D
            return payload
        }

        for step in 0 ..< 2 {
            let cipher = try XCTUnwrap(OttaiCrypto.encryptPayload(nineByteNotify(300 + step), sessionKeyHex: oldKey))
            let plain = try XCTUnwrap(OttaiCrypto.decryptPayload(cipher, sessionKeyHex: oldKey))
            XCTAssertEqual(plain.count, 24)
            let records = OttaiParser.frameRecords(plain, deviceVersion: version, learned: 9)
            XCTAssertEqual(records.count, 1)
            let dataNo = try XCTUnwrap(records.last.flatMap(OttaiParser.parseRecord)).dataNo
            XCTAssertEqual(dataNo, 300 + step)
            XCTAssertEqual(monitor.observe(latestDataNo: dataNo, nowMs: t0 + Int64(step) * minute), .coherent)
        }

        // the sensor moved to the rotated key while the driver still decrypts with the old one
        var verdicts = [OttaiSessionKeyMonitor.Verdict]()
        for step in 0 ..< 3 {
            let cipher = try XCTUnwrap(OttaiCrypto.encryptPayload(nineByteNotify(302 + step), sessionKeyHex: rotatedKey))
            let bogus = try XCTUnwrap(OttaiCrypto.decryptPayload(cipher, sessionKeyHex: oldKey))
            // the second block no longer ends in zero bytes: nothing is trimmed, two records
            XCTAssertEqual(bogus.count, 32)
            let records = OttaiParser.frameRecords(bogus, deviceVersion: version, learned: 9)
            XCTAssertEqual(records.count, 2)
            let dataNo = try XCTUnwrap(records.last.flatMap(OttaiParser.parseRecord)).dataNo
            verdicts.append(monitor.observe(latestDataNo: dataNo, nowMs: t0 + Int64(2 + step) * minute))
        }
        XCTAssertEqual(verdicts, [.incoherent, .incoherent, .staleSessionKey])
    }

    func testASingleCorruptFrameDoesNotReconnectAndTheNextGoodOneRecovers() {
        var monitor = OttaiSessionKeyMonitor()
        XCTAssertEqual(monitor.observe(latestDataNo: 1600, nowMs: t0), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 34044, nowMs: t0 + minute), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 1602, nowMs: t0 + 2 * minute), .coherent)
    }

    func testAPollReplayNeitherCorroboratesACorruptFrameNorCountsAgain() {
        var monitor = OttaiSessionKeyMonitor()
        XCTAssertEqual(monitor.observe(latestDataNo: 1600, nowMs: t0), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 34044, nowMs: t0 + minute), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 34044, nowMs: t0 + minute + 10_000), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 34044, nowMs: t0 + minute + 20_000), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 34044, nowMs: t0 + minute + 30_000), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 1602, nowMs: t0 + 2 * minute), .coherent)
    }

    func testAGenuineCounterResetIsCorroboratedByTheNextMinute() {
        var monitor = OttaiSessionKeyMonitor()
        XCTAssertEqual(monitor.observe(latestDataNo: 1600, nowMs: t0), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 0, nowMs: t0 + minute), .incoherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 1, nowMs: t0 + 2 * minute), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: 2, nowMs: t0 + 3 * minute), .coherent)
    }

    func testDaysOfflineAndClockStepsStayCoherent() {
        var monitor = OttaiSessionKeyMonitor()
        let fiveDays = 5 * 24 * 60 * minute
        let afterGap = 300 + 5 * 24 * 60
        XCTAssertEqual(monitor.observe(latestDataNo: afterGap, nowMs: t0 + fiveDays, knownAcceptedDataNo: 300, knownAcceptedAtMs: t0), .coherent)
        // the phone clock stepped two hours back while streaming
        XCTAssertEqual(monitor.observe(latestDataNo: afterGap + 1, nowMs: t0 + fiveDays - 120 * minute), .coherent)
        // a re-read of the same record, and records a little out of order
        XCTAssertEqual(monitor.observe(latestDataNo: afterGap + 1, nowMs: t0 + fiveDays), .coherent)
        XCTAssertEqual(monitor.observe(latestDataNo: afterGap - 5, nowMs: t0 + fiveDays + 1_000), .coherent)
    }

    func testAnOldAnchorRefusesAnArbitraryCounterInsideTheGap() {
        var monitor = OttaiSessionKeyMonitor()
        let fiveDays = 5 * 24 * 60 * minute
        XCTAssertEqual(monitor.observe(latestDataNo: 4000, nowMs: t0 + fiveDays, knownAcceptedDataNo: 300, knownAcceptedAtMs: t0), .incoherent)
        // a gap past 65535 minutes widens no window
        let sixtyDays = 60 * 24 * 60 * minute
        XCTAssertEqual(monitor.observe(latestDataNo: 50000, nowMs: t0 + sixtyDays, knownAcceptedDataNo: 300, knownAcceptedAtMs: t0), .incoherent)
    }

    func testCoherentCeilingDropsStillShowAStaleStartBound() {
        XCTAssertTrue(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: -1, currentDataNo: 15000, live: true))
        XCTAssertTrue(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 15000, currentDataNo: 15001, live: true))
        XCTAssertTrue(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 15001, currentDataNo: 15002, live: true))
        XCTAssertTrue(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 15000, currentDataNo: 15018, live: false))
        XCTAssertTrue(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 15018, currentDataNo: 15000, live: false))
        XCTAssertFalse(OttaiSessionKeyMonitor.isCoherentCeilingDrop(previousDataNo: 15000, currentDataNo: 51841, live: false))
    }

    func testTheReconnectBackoffGrowsToFiveMinutesAndAResetForgetsTheStream() {
        XCTAssertEqual(OttaiSessionKeyMonitor.reconnectDelayMs(attempt: 1), 2_000)
        XCTAssertEqual(OttaiSessionKeyMonitor.reconnectDelayMs(attempt: 2), 30_000)
        XCTAssertEqual(OttaiSessionKeyMonitor.reconnectDelayMs(attempt: 3), 120_000)
        XCTAssertEqual(OttaiSessionKeyMonitor.reconnectDelayMs(attempt: 4), 300_000)
        XCTAssertEqual(OttaiSessionKeyMonitor.reconnectDelayMs(attempt: 10), 300_000)

        var monitor = OttaiSessionKeyMonitor()
        _ = monitor.observe(latestDataNo: 300, nowMs: t0)
        _ = monitor.observe(latestDataNo: 51842, nowMs: t0 + minute)
        _ = monitor.observe(latestDataNo: 9483, nowMs: t0 + 2 * minute)
        monitor.reset()
        XCTAssertEqual(monitor.observe(latestDataNo: 304, nowMs: t0 + 3 * minute), .coherent)
    }

    // MARK: the ceiling

    private static let now: Int64 = 1_760_000_000_000

    /// A sensor activated 1000 minutes ago: records past 1120 are dropped.
    private func pipelineAtCounter1000() -> OttaiPipeline {
        return OttaiPipeline(activeTimeMs: Self.now - 1000 * 60_000)
    }

    private func feed(_ pipeline: inout OttaiPipeline, dataNo: Int, live: Bool = true) -> OttaiFrameResult {
        let record = OttaiRecord(dataNo: dataNo, voltage: 0, runtimeSec: dataNo * 60, rawCurrent: 10000, temperatureC: 32, recordBytes: [UInt8](repeating: 0, count: 12))
        let reading = OttaiReading(record: record, adjustGlucose: 5.0, monitorTimeMs: 0, valid: true, formulaFailed: false)
        return pipeline.processFrame([reading], live: live, notify: false, receivedAtMs: Self.now, nowMs: Self.now)
    }

    func testRandomCountersNeverSwitchTheCeilingOff() {
        var pipeline = pipelineAtCounter1000()
        for dataNo in [51842, 9483, 39054, 17466, 2376, 63118] {
            XCTAssertEqual(feed(&pipeline, dataNo: dataNo).dropped, 1)
        }
        XCTAssertFalse(pipeline.ceilingDistrusted)
    }

    func testACoherentStreamPastAStaleBoundStillSwitchesTheCeilingOff() {
        var pipeline = pipelineAtCounter1000()
        for dataNo in [20000, 20001, 20002] {
            XCTAssertEqual(feed(&pipeline, dataNo: dataNo).dropped, 1)
        }
        XCTAssertTrue(pipeline.ceilingDistrusted)
    }
}

// MARK: - activation

/// Expected values come from Glucy's Kotlin (`activationMaxActiveCandidatesMs`, `encryptPayload`,
/// `encryptActivateCmd`, `intToBytesLE`) run unchanged on the JVM.
final class OttaiActivationTests: XCTestCase {

    private static let day: Int64 = 24 * 3600 * 1000
    private static let sessionKey = "7f3a9c01d4e5b6a7c8d9e0f1a2b3c4d5"

    private func candidateDays(_ cloudDays: Int64) -> [Int64] {
        return OttaiConstants.activationLifetimeCandidatesMs(cloudActiveExpireMs: cloudDays * Self.day).map { $0 / Self.day }
    }

    func testLifetimeCandidates() {
        let usual: [Int64] = [30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15]
        for cloud: Int64 in [0, 15, 28, 30, 9, 46] {
            XCTAssertEqual(candidateDays(cloud), usual, "cloud \(cloud)")
        }
        XCTAssertEqual(candidateDays(31), [31] + usual)
        XCTAssertEqual(candidateDays(40), [40] + usual)
        XCTAssertEqual(candidateDays(12), usual + [12])
    }

    func testWritePayloads() throws {
        XCTAssertEqual(OttaiHex.string(OttaiActivationPayload.clock(unixSeconds: 1_796_731_200)), "40f1176b")
        let thirtyDays = try XCTUnwrap(OttaiActivationPayload.lifetime(ms: 30 * Self.day, sessionKeyHex: Self.sessionKey))
        XCTAssertEqual(OttaiHex.string(thirtyDays), "2a827af5c64bac6bb1993cfc91865220")
        let fifteenDays = try XCTUnwrap(OttaiActivationPayload.lifetime(ms: 15 * Self.day, sessionKeyHex: Self.sessionKey))
        XCTAssertEqual(OttaiHex.string(fifteenDays), "91cabb0eec263fe7343418885a4cefe1")
        XCTAssertEqual(OttaiHex.string(OttaiActivationPayload.retention(retainTimeMs: 0)), "00a302000000000004")
        XCTAssertEqual(OttaiHex.string(OttaiActivationPayload.retention(retainTimeMs: 100_000_000)), "a08601000000000004")
        let command = try XCTUnwrap(OttaiActivationPayload.command(sessionKeyHex: Self.sessionKey))
        XCTAssertEqual(OttaiHex.string(command), "6fa17a8455fddb1339bbb9f8b3eebcf8")
        XCTAssertNil(OttaiActivationPayload.command(sessionKeyHex: ""))
    }

    func testTheWritesComeInOrderAndEndInTheConfirmation() {
        var activation = OttaiActivation(requestedAtMs: 0, cloudActiveExpireMs: 0)
        XCTAssertNil(activation.step)
        activation.begin()
        XCTAssertEqual(activation.step, .clock)
        XCTAssertTrue(activation.isWriting)
        activation.writeAccepted()
        XCTAssertEqual(activation.step, .lifetime)
        XCTAssertEqual(activation.lifetimeMs, 30 * Self.day)
        activation.writeAccepted()
        XCTAssertEqual(activation.step, .retention)
        activation.writeAccepted()
        XCTAssertEqual(activation.step, .command)
        XCTAssertTrue(activation.isWriting)
        activation.writeAccepted()
        XCTAssertEqual(activation.step, .confirming)
        XCTAssertFalse(activation.isWriting)
        activation.writeAccepted()
        XCTAssertEqual(activation.step, .confirming)
    }

    func testARefusedLifetimeTriesTheNextShorterOneAfterANewSignIn() {
        var activation = OttaiActivation(requestedAtMs: 0, cloudActiveExpireMs: 0)
        for days: Int64 in [30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16] {
            activation.begin()
            activation.writeAccepted()
            XCTAssertEqual(activation.lifetimeMs, days * Self.day)
            XCTAssertTrue(activation.lifetimeRefused())
            XCTAssertNil(activation.step)
            XCTAssertFalse(activation.isWriting)
        }
        activation.begin()
        activation.writeAccepted()
        XCTAssertEqual(activation.lifetimeMs, 15 * Self.day)
        XCTAssertFalse(activation.lifetimeRefused(), "nothing shorter is left")
        XCTAssertEqual(activation.step, .lifetime)
    }

    func testOnlyARefusedLifetimeIsTriedAgain() {
        var activation = OttaiActivation(requestedAtMs: 0, cloudActiveExpireMs: 0)
        activation.begin()
        XCTAssertFalse(activation.lifetimeRefused())
        XCTAssertEqual(activation.step, .clock)
    }

    func testOnlyAWaitingRequestExpires() {
        let requested: Int64 = 5_000_000
        let late = requested + 10 * 60_000
        var activation = OttaiActivation(requestedAtMs: requested, cloudActiveExpireMs: 0)
        XCTAssertFalse(activation.isExpired(at: late - 1))
        XCTAssertTrue(activation.isExpired(at: late))
        activation.begin()
        XCTAssertFalse(activation.isExpired(at: late), "a write on its way is not dropped")
    }

    func testTheConfirmationIsReadFourTimes() {
        var activation = OttaiActivation(requestedAtMs: 0, cloudActiveExpireMs: 0)
        XCTAssertFalse(activation.nextConfirmRead())
        activation.begin()
        for _ in 0..<4 { activation.writeAccepted() }
        XCTAssertEqual(activation.step, .confirming)
        for _ in 0..<4 { XCTAssertTrue(activation.nextConfirmRead()) }
        XCTAssertFalse(activation.nextConfirmRead())
    }

    func testAStatusThatDoesNotSayRunningIsReadAgainWhileReadsAreLeft() {
        var activation = OttaiActivation(requestedAtMs: 0, cloudActiveExpireMs: 0)
        activation.begin()
        XCTAssertFalse(activation.confirmsAgain(commandOnThisLink: true), "nothing to confirm before the command")
        for _ in 0..<4 { activation.writeAccepted() }
        // the link dropped right after the command: the next sign-in still has its reads
        XCTAssertTrue(activation.confirmsAgain(commandOnThisLink: false))
        while activation.nextConfirmRead() {}
        XCTAssertFalse(activation.confirmsAgain(commandOnThisLink: false))
        // with none left on the command's own link, one more sign-in reads the status
        XCTAssertTrue(activation.confirmsAgain(commandOnThisLink: true))
    }

    func testTheMaterialKeepsTheRetainTimeAndOldItemsStillLoad() throws {
        let keys = String(repeating: "ab", count: 96)
        let json = "{\"v\":1,\"sensorId\":\"AABBCCDDEEFF\",\"keyAHex\":\"\(keys)\",\"retainTimeMs\":259200000}"
        XCTAssertEqual(OttaiMaterials.parse(json: json).materials?.retainTimeMs, 259_200_000)
        let without = "{\"v\":1,\"sensorId\":\"AABBCCDDEEFF\",\"keyAHex\":\"\(keys)\"}"
        let parsed = try XCTUnwrap(OttaiMaterials.parse(json: without).materials)
        XCTAssertNil(parsed.retainTimeMs)
        // an item the earlier build saved to the Keychain has no such key
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(parsed)) as? [String: Any])
        stored.removeValue(forKey: "retainTimeMs")
        let decoded = try JSONDecoder().decode(OttaiMaterials.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertEqual(decoded, parsed)
    }
}
