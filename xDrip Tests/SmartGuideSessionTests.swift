//
//  SmartGuideSessionTests.swift
//  xdripTests
//
//  The clock arithmetic, which readings are stored, the backfill planner and its limits, the calibration rules, the
//  retry arithmetic and the per-address state of the SmartGuide driver. The planner expectations are the output of
//  `backfill_plan` in `tools/smartguide_reference.py`; the calibration frame is `ops_calibration(120, 590, 1310)` of
//  the same script; the rest is plain arithmetic on the constants of the code, written down before running anything.
//  Nothing here talks to a sensor and the driver was never tried on one.
//

import XCTest
@testable import xdrip

final class SmartGuideClockTests: XCTestCase {

    func testRecordTimeIsStartPlusOffsetButNeverInTheFuture() {
        XCTAssertEqual(SmartGuideClock.timestamp(startSeconds: 1_000_000, offsetMinutes: 10, now: 2_000_000), 1_000_600)
        XCTAssertEqual(SmartGuideClock.timestamp(startSeconds: 1_000_000, offsetMinutes: 10, now: 1_000_300), 1_000_300)
    }

    func testOffsetNowAndStartFromStatus() {
        XCTAssertEqual(SmartGuideClock.offsetMinutes(startSeconds: 1_000_000, now: 1_000_000 + 600), 10)
        XCTAssertEqual(SmartGuideClock.offsetMinutes(startSeconds: 1_000_000, now: 1_000_000 + 659), 10)
        XCTAssertEqual(SmartGuideClock.offsetMinutes(startSeconds: 1_000_000, now: 999_000), 0)
        XCTAssertEqual(SmartGuideClock.offsetMinutes(startSeconds: 0, now: 999_000), 0)
        XCTAssertEqual(SmartGuideClock.startFromStatus(timeOffsetMinutes: 300, now: 1_000_000), 1_000_000 - 18_000)
    }

    func testTheStoredStartSurvivesJitterButNotANewSession() {
        XCTAssertEqual(SmartGuideStartPolicy.resolvedStart(stored: 1_000_000, estimated: 1_000_090), 1_000_000)
        XCTAssertEqual(SmartGuideStartPolicy.resolvedStart(stored: 1_000_000, estimated: 999_880), 1_000_000)
        XCTAssertEqual(SmartGuideStartPolicy.resolvedStart(stored: 1_000_000, estimated: 1_000_120), 1_000_000)
        XCTAssertEqual(SmartGuideStartPolicy.resolvedStart(stored: 1_000_000, estimated: 1_000_121), 1_000_121)
        XCTAssertEqual(SmartGuideStartPolicy.resolvedStart(stored: 0, estimated: 1_000_121), 1_000_121)
    }

    func testTheSessionStartLabelIsRewrittenOnlyBeyondTwoMinutes() {
        XCTAssertFalse(SmartGuideStartPolicy.labelNeedsRewrite(label: 1_000_120, start: 1_000_000))
        XCTAssertTrue(SmartGuideStartPolicy.labelNeedsRewrite(label: 1_000_121, start: 1_000_000))
        XCTAssertTrue(SmartGuideStartPolicy.labelNeedsRewrite(label: 999_000, start: 1_000_000))
        XCTAssertFalse(SmartGuideStartPolicy.labelNeedsRewrite(label: nil, start: 1_000_000))
        XCTAssertFalse(SmartGuideStartPolicy.labelNeedsRewrite(label: 1_000_000, start: 0))
    }

    func testANewSessionIsAnnouncedWhenTheStartMovedByMoreThanAnHour() {
        XCTAssertTrue(SmartGuideStartPolicy.isNewSession(announced: 0, start: 1_000_000))
        XCTAssertFalse(SmartGuideStartPolicy.isNewSession(announced: 1_000_000, start: 1_003_600))
        XCTAssertTrue(SmartGuideStartPolicy.isNewSession(announced: 1_000_000, start: 1_003_601))
        XCTAssertFalse(SmartGuideStartPolicy.isNewSession(announced: 1_000_000, start: 0))
    }
}

final class SmartGuideReadingPolicyTests: XCTestCase {

    private func measurement(_ glucose: Float, octets: SmartGuideAnnunciation? = nil) -> SmartGuideMeasurement {
        return SmartGuideMeasurement(glucose: glucose, timeOffsetMinutes: 10, trend: nil, quality: nil, annunciation: octets, secured: false)
    }

    func testANumberIsStored() {
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(120)), .accept(120))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(Float(112.3))), .accept(112.3))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(600)), .accept(600))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(1)).mgdl, 1)
    }

    func testLowIsStoredAs38() {
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(-Float.infinity)), .low)
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(-Float.infinity)).mgdl, 38)
    }

    func testWhatXDripPlusRefusesIsRefused() {
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(Float.nan)), .skip(.notANumber))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(Float.infinity)), .skip(.positiveInfinity))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(-5)), .skip(.notPositive))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(601)), .skip(.tooHigh))
        XCTAssertNil(SmartGuideReadingPolicy.decide(measurement(Float.nan)).mgdl)
    }

    func testZeroIsRefusedByTheFork() {
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(0)), .skip(.notPositive))
    }

    func testAMalfunctionOrDeviceFaultWithholdsTheValue() {
        let malfunction = SmartGuideAnnunciation(warning: 0x08, calibrationTemperature: 0, status: 0)
        let fault = SmartGuideAnnunciation(warning: 0x20, calibrationTemperature: 0, status: 0)
        let batteryLow = SmartGuideAnnunciation(warning: 0x02, calibrationTemperature: 0, status: 0)
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(120, octets: malfunction)), .skip(.sensorFault))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(120, octets: fault)), .skip(.sensorFault))
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(120, octets: batteryLow)), .accept(120))
        // a LOW from a faulty sensor is not stored either
        XCTAssertEqual(SmartGuideReadingPolicy.decide(measurement(-Float.infinity, octets: malfunction)), .skip(.sensorFault))
    }
}

final class SmartGuideBackfillTests: XCTestCase {

    private let full = Array(stride(from: 0, through: 1000, by: 5))

    func testNoHoleNoRequest() {
        XCTAssertNil(SmartGuideBackfillPlanner.plan(received: full, nowOffset: 1000, periodMinutes: 5))
        XCTAssertNil(SmartGuideBackfillPlanner.plan(received: Array(500...1000), nowOffset: 1000, periodMinutes: 1))
    }

    func testAHoleInTheMiddleOfTheWindowIsAskedWithMargins() {
        let withHole = full.filter { !(400...600).contains($0) }
        // the window starts at 520, so only the part of the hole inside it counts
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: withHole, nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 515, endMinutes: 610))
    }

    func testAHoleBetweenTwoReadingsInsideTheWindow() {
        let withHole = full.filter { !(700...800).contains($0) }
        // readings at 695 and 805 border the hole: asked from 690 to 810
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: withHole, nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 690, endMinutes: 810))
    }

    func testTheNewestReadingMayBeTwoPeriodsOldBeforeItIsAHole() {
        // 10 minutes old: still fine; 15 minutes old: a hole
        XCTAssertNil(SmartGuideBackfillPlanner.plan(received: full.filter { $0 <= 990 }, nowOffset: 1000, periodMinutes: 5))
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: full.filter { $0 <= 985 }, nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 980, endMinutes: 1005))
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: full.filter { $0 <= 970 }, nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 965, endMinutes: 1005))
    }

    func testAnEmptyLedgerAsksForTheWholeWindow() {
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: [], nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 515, endMinutes: 1005))
        // a sensor younger than the window starts at its first minute
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: [], nowOffset: 100, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 0, endMinutes: 105))
    }

    func testAMissingStartOfTheWindowIsAHoleToo() {
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: full.filter { $0 >= 700 }, nowOffset: 1000, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 515, endMinutes: 705))
        XCTAssertEqual(SmartGuideBackfillPlanner.plan(received: Array(stride(from: 0, to: 90, by: 5)), nowOffset: 100, periodMinutes: 5),
                       SmartGuideBackfillRange(startMinutes: 80, endMinutes: 105))
    }

    func testTheLedgerKeepsWhatIsInReachSortedAndUnique() {
        XCTAssertEqual(SmartGuideLedger.merged([5, 10], adding: [10, 15], nowOffset: 20), [5, 10, 15])
        XCTAssertEqual(SmartGuideLedger.merged([100, 460, 500], adding: [499], nowOffset: 1000), [460, 499, 500])
        XCTAssertEqual(SmartGuideLedger.merged([], adding: [], nowOffset: 10), [])
        XCTAssertEqual(SmartGuideLedger.reachMinutes, 540)
    }

    func testARequestIsLimitedToOnePerFiveMinutesAndTheSameRangeToOnePerHour() {
        let range = SmartGuideBackfillRange(startMinutes: 10, endMinutes: 50)
        let other = SmartGuideBackfillRange(startMinutes: 20, endMinutes: 50)
        let now: Int64 = 1_000_000
        XCTAssertTrue(SmartGuideBackfillGate.allows(range: range, lastRange: nil, lastRequestSeconds: 0, now: now))
        XCTAssertFalse(SmartGuideBackfillGate.allows(range: other, lastRange: range, lastRequestSeconds: now - 299, now: now))
        XCTAssertTrue(SmartGuideBackfillGate.allows(range: other, lastRange: range, lastRequestSeconds: now - 300, now: now))
        XCTAssertFalse(SmartGuideBackfillGate.allows(range: range, lastRange: range, lastRequestSeconds: now - 3599, now: now))
        XCTAssertTrue(SmartGuideBackfillGate.allows(range: range, lastRange: range, lastRequestSeconds: now - 3600, now: now))
    }
}

final class SmartGuideCalibrationTests: XCTestCase {

    private let now: Int64 = 1_796_727_739

    func testAFingerstickIsTakenWithinTheLimits() {
        XCTAssertEqual(SmartGuideCalibrationPolicy.accept(mgdl: 120.4, timestamp: now - 60, now: now),
                       SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 60))
        XCTAssertEqual(SmartGuideCalibrationPolicy.accept(mgdl: 119.5, timestamp: now, now: now)?.mgdl, 120)
        XCTAssertNotNil(SmartGuideCalibrationPolicy.accept(mgdl: 40, timestamp: now, now: now))
        XCTAssertNotNil(SmartGuideCalibrationPolicy.accept(mgdl: 400, timestamp: now - 3600, now: now))
        XCTAssertNil(SmartGuideCalibrationPolicy.accept(mgdl: 39.4, timestamp: now, now: now))
        XCTAssertNil(SmartGuideCalibrationPolicy.accept(mgdl: 400.6, timestamp: now, now: now))
        XCTAssertNil(SmartGuideCalibrationPolicy.accept(mgdl: 120, timestamp: now - 3601, now: now))
        XCTAssertNil(SmartGuideCalibrationPolicy.accept(mgdl: 120, timestamp: now + 6, now: now))
        XCTAssertNotNil(SmartGuideCalibrationPolicy.accept(mgdl: 120, timestamp: now + 5, now: now))
        XCTAssertNil(SmartGuideCalibrationPolicy.accept(mgdl: Double.nan, timestamp: now, now: now))
    }

    func testTheFrameCarriesTheOffsetsFromTheSessionStart() {
        let start = now - 10 * 3600
        let pending = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 600)
        // reference at minute 590 of the session, the next one due 12 hours later at minute 1310
        let decision = SmartGuideCalibrationPolicy.decide(pending: pending, startSeconds: start, now: now, calibrationNotAllowed: false)
        XCTAssertEqual(decision, .write(SmartGuideTestSupport.bytes("04 78 00 4E 02 11 1E 05 00 00 00 B8 77")))
    }

    func testItWaitsWhileTheSensorDoesNotAllowCalibration() {
        let pending = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 600)
        XCTAssertEqual(SmartGuideCalibrationPolicy.decide(pending: pending, startSeconds: now - 10 * 3600, now: now, calibrationNotAllowed: true), .wait)
    }

    func testItIsDroppedAfterEightHoursOrWhenItPrecedesTheSession() {
        let start = now - 20 * 3600
        let old = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 8 * 3600)
        XCTAssertEqual(SmartGuideCalibrationPolicy.decide(pending: old, startSeconds: start, now: now, calibrationNotAllowed: false), .drop)
        let almostOld = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 8 * 3600 + 1)
        if case .write = SmartGuideCalibrationPolicy.decide(pending: almostOld, startSeconds: start, now: now, calibrationNotAllowed: false) {
        } else {
            XCTFail("a calibration just under eight hours old is still written")
        }
        let beforeSession = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: now - 600)
        XCTAssertEqual(SmartGuideCalibrationPolicy.decide(pending: beforeSession, startSeconds: now - 300, now: now, calibrationNotAllowed: false), .drop)
        XCTAssertEqual(SmartGuideCalibrationPolicy.decide(pending: beforeSession, startSeconds: 0, now: now, calibrationNotAllowed: false), .drop)
    }
}

final class SmartGuidePolicyTests: XCTestCase {

    func testFailureBackoffDoublesFromFiveSecondsAndStopsAtEightySeconds() {
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 0), 5)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 1), 5)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 2), 10)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 3), 20)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 4), 40)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 5), 80)
        XCTAssertEqual(SmartGuidePolicy.failureBackoff(failures: 1000), 80)
    }

    /// A sensor that delivers is asked for again while the app is still awake after the disconnect.
    func testADeliveringSensorIsAskedForAgainWithinEightSeconds() {
        XCTAssertEqual(SmartGuidePolicy.reconnectDelay(failures: 1, hasDelivered: true), 5)
        XCTAssertEqual(SmartGuidePolicy.reconnectDelay(failures: 2, hasDelivered: true), 8)
        XCTAssertEqual(SmartGuidePolicy.reconnectDelay(failures: 1000, hasDelivered: true), 8)
    }

    func testASensorThatIsStillBeingPairedKeepsTheGrowingPause() {
        XCTAssertEqual(SmartGuidePolicy.reconnectDelay(failures: 2, hasDelivered: false), 10)
        XCTAssertEqual(SmartGuidePolicy.reconnectDelay(failures: 1000, hasDelivered: false), 80)
    }

    func testTheSilenceTimeoutIsTwoPeriodsPlusTenMinutesAndAtLeastTwentyMinutes() {
        XCTAssertEqual(SmartGuidePolicy.silenceTimeout(periodMinutes: 5), 1200)
        XCTAssertEqual(SmartGuidePolicy.silenceTimeout(periodMinutes: 1), 1200)
        XCTAssertEqual(SmartGuidePolicy.silenceTimeout(periodMinutes: 0), 1200)
        XCTAssertEqual(SmartGuidePolicy.silenceTimeout(periodMinutes: 15), 2400)
    }
}

final class SmartGuideStateTests: XCTestCase {

    private let address = "test-smartguide-state"

    override func tearDown() {
        SmartGuideDeviceStore.clear(address: address)
        super.tearDown()
    }

    func testANewAddressHasAnEmptyState() {
        SmartGuideDeviceStore.clear(address: address)
        let state = SmartGuideDeviceStore.load(address: address)
        XCTAssertEqual(state, SmartGuideDeviceState())
        XCTAssertEqual(state.sensorStartSeconds, 0)
        XCTAssertTrue(state.receivedOffsets.isEmpty)
        XCTAssertFalse(state.writesSessionStart)
        XCTAssertTrue(state.annunciation.isClear)
    }

    func testUpdatesSurviveALoad() {
        let range = SmartGuideBackfillRange(startMinutes: 10, endMinutes: 50)
        SmartGuideDeviceStore.update(address: address) {
            $0.serial = "1234"
            $0.sensorStartSeconds = 1_796_112_000
            $0.receivedOffsets = [5, 10, 15]
            $0.lastBackfill = range
            $0.pendingCalibration = SmartGuidePendingCalibration(mgdl: 120, timestampSeconds: 1_796_727_000)
            $0.calibrationOutcome = .queued
            $0.statusOctet = 0x40
            $0.problem = .silent
            $0.writesSessionStart = true
        }
        let state = SmartGuideDeviceStore.load(address: address)
        XCTAssertEqual(state.serial, "1234")
        XCTAssertEqual(state.sensorStartSeconds, 1_796_112_000)
        XCTAssertEqual(state.receivedOffsets, [5, 10, 15])
        XCTAssertEqual(state.lastBackfill, range)
        XCTAssertEqual(state.pendingCalibration?.mgdl, 120)
        XCTAssertEqual(state.calibrationOutcome, .queued)
        XCTAssertTrue(state.annunciation.resultLowerThanDeviceCanProcess)
        XCTAssertEqual(state.problem, .silent)
        XCTAssertTrue(state.writesSessionStart)

        SmartGuideDeviceStore.clear(address: address)
        XCTAssertEqual(SmartGuideDeviceStore.load(address: address), SmartGuideDeviceState())
    }
}
