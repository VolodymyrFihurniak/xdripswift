//
//  Libre2FrameAssemblerTests.swift
//  xdripTests
//
//  Created by Paul Plant on 31/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
@testable import xdrip

final class Libre2FrameAssemblerTests: XCTestCase {
    func testNativeFrameDistinguishesLiveGlucoseFromHistory() throws {
        var frame = Data(repeating: 0, count: 44)
        for i in 0..<7 {
            frame[i * 4] = UInt8(160 + i)
        }
        frame[40] = 100
        let arrival = Date(timeIntervalSince1970: 1_700_000_000)
        let readings = Libre2BLEUtilities.parseBLEData(
            frame, libre1DerivedAlgorithmParameters: nil, newestReadingDate: arrival
        ).bleGlucose

        let latest = try XCTUnwrap(readings.first)
        XCTAssertEqual(latest.timeStamp, arrival)
        XCTAssertFalse(latest.isHistoricalCollection)
        let previous = try XCTUnwrap(readings.dropFirst().first)
        XCTAssertLessThan(previous.timeStamp, arrival)
        XCTAssertEqual(previous.backfilledAt, arrival)
        XCTAssertTrue(previous.isHistoricalCollection)
    }

    func testFrameHistoryUsesTheSameSensorMinuteAsAnEarlierLiveFrame() {
        let earlierFrame = Date(timeIntervalSince1970: 1_700_000_000.25)
        let newerFrame = earlierFrame.addingTimeInterval(122)
        let liveMinute = Libre2BLEUtilities.sensorMinute(for: earlierFrame, newestReadingAt: earlierFrame, frameSensorMinute: 100)
        let recoveredMinute = Libre2BLEUtilities.sensorMinute(for: newerFrame.addingTimeInterval(-120),
                                                            newestReadingAt: newerFrame, frameSensorMinute: 102)
        XCTAssertEqual(liveMinute, 100)
        XCTAssertEqual(recoveredMinute, liveMinute)
        XCTAssertNil(Libre2BLEUtilities.sensorMinute(for: newerFrame.addingTimeInterval(-120),
                                                    newestReadingAt: newerFrame, frameSensorMinute: 1))
    }

    func testConsecutiveFramesCompleteWithoutWaitingForTimeout() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6)
        let start = ContinuousClock.now

        XCTAssertEqual(assembler.append(Data([0, 1]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(assembler.append(Data([2, 3]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(
            assembler.append(Data([4, 5]), arrival: start).frameResult,
            .complete(frame: Data([0, 1, 2, 3, 4, 5]), assemblyDuration: 0)
        )

        XCTAssertEqual(assembler.append(Data([6, 7, 8]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(
            assembler.append(Data([9, 10, 11]), arrival: start).frameResult,
            .complete(frame: Data([6, 7, 8, 9, 10, 11]), assemblyDuration: 0)
        )
    }

    func testPartialFrameIsDiscardedAfterAssemblyTimeout() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6, assemblyTimeout: .seconds(3))
        let start = ContinuousClock.now

        XCTAssertEqual(assembler.append(Data([0, 1, 2]), arrival: start).frameResult, .incomplete)

        let resultAfterTimeout = assembler.append(
            Data([3, 4, 5]),
            arrival: start.advanced(by: .seconds(4))
        )

        XCTAssertEqual(resultAfterTimeout.frameResult, .incomplete)
        XCTAssertEqual(
            resultAfterTimeout.timedOutPartialFrame,
            Libre2FrameAssembler.TimedOutPartialFrame(discardedByteCount: 3, assemblyDuration: 4)
        )

        // The fragment that exposed the timeout must remain as the start of the next frame.
        XCTAssertEqual(
            assembler.append(Data([6, 7, 8]), arrival: start.advanced(by: .seconds(5))).frameResult,
            .complete(frame: Data([3, 4, 5, 6, 7, 8]), assemblyDuration: 1)
        )
    }

    func testOversizedFrameIsDiscardedAndNextFrameCanComplete() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6)
        let start = ContinuousClock.now

        XCTAssertEqual(
            assembler.append(Data([0, 1, 2, 3, 4, 5, 6]), arrival: start).frameResult,
            .oversized(receivedByteCount: 7)
        )
        XCTAssertEqual(
            assembler.append(Data([7, 8, 9, 10, 11, 12]), arrival: start).frameResult,
            .complete(frame: Data([7, 8, 9, 10, 11, 12]), assemblyDuration: 0)
        )
    }
}

// MARK: - Libre sensor activation

/// Expected bytes were computed with a Python port of `PreLibre2.usefulFunction` and the Libre crc.
final class LibreSensorActivationTests: XCTestCase {
    private let sensorUID = Data([0x5E, 0x07, 0x1D, 0x00, 0x00, 0xA4, 0x07, 0xE0])
    private let libre2PatchInfo = Data([0x9D, 0x08, 0x30, 0x01, 0x00, 0x00])
    private let libre1PatchInfo = Data([0xDF, 0x00, 0x00, 0x01, 0x00, 0x00])

    private func hex(_ text: String) -> Data {
        Data(stride(from: 0, to: text.count, by: 2).map { offset -> UInt8 in
            let start = text.index(text.startIndex, offsetBy: offset)
            return UInt8(text[start ..< text.index(start, offsetBy: 2)], radix: 16)!
        })
    }

    /// A plain 344-byte FRAM whose 24-byte header (valid crc) holds `state` at byte 4.
    private func plainFRAM(state: UInt8) -> Data {
        let headers: [UInt8: String] = [
            1: "a23600000111111111111111111111111111111111111111",
            2: "34e100000211111111111111111111111111111111111111",
            3: "cf8b00000311111111111111111111111111111111111111",
        ]
        return hex(headers[state]!) + Data(repeating: 0, count: 320)
    }

    /// Libre 2 FRAM as the sensor holds it: the decryption is an xor, so it also encrypts.
    private func libre2FRAM(state: UInt8, patchInfo: Data) -> Data {
        Data(PreLibre2.decryptFRAM(Array(sensorUID), Array(patchInfo), Array(plainFRAM(state: state))))
    }

    func testHeaderCrcCheck() {
        XCTAssertTrue(Crc.libreHeaderCrcIsValid(plainFRAM(state: 1)))
        var damaged = plainFRAM(state: 1)
        damaged[4] = 0x03
        XCTAssertFalse(Crc.libreHeaderCrcIsValid(damaged))
        XCTAssertFalse(Crc.libreHeaderCrcIsValid(Data(repeating: 0, count: 10)))
    }

    func testNewLibre2SensorGetsTheActivateSubcommand() {
        let fram = libre2FRAM(state: 1, patchInfo: libre2PatchInfo)
        XCTAssertNotEqual(fram.prefix(24), plainFRAM(state: 1).prefix(24))
        XCTAssertEqual(LibreSensorActivation.state(patchInfo: libre2PatchInfo, fram: fram, sensorUID: sensorUID), .notYetStarted)
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre2PatchInfo, fram: fram, sensorUID: sensorUID),
                       .activate(code: 0xA1, parameters: hex("1ba0ef6cd2")))
        // Libre 2 Plus EU (C6) and the 7F Libre 2 use the same command.
        for patchInfo in [Data([0xC6, 0x09, 0x31, 0x01, 0x00, 0x00]), Data([0x7F, 0x0E, 0x30, 0x01, 0x00, 0x00])] {
            let plan = LibreSensorActivation.plan(patchInfo: patchInfo, fram: libre2FRAM(state: 1, patchInfo: patchInfo), sensorUID: sensorUID)
            XCTAssertEqual(plan, .activate(code: 0xA1, parameters: hex("1ba0ef6cd2")))
        }
    }

    func testNewLibre1SensorGetsTheA0Command() {
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre1PatchInfo, fram: plainFRAM(state: 1), sensorUID: sensorUID),
                       .activate(code: 0xA0, parameters: Data([0xC2, 0xAD, 0x75, 0x21])))
    }

    func testRunningSensorsAreLeftAlone() {
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre1PatchInfo, fram: plainFRAM(state: 2), sensorUID: sensorUID),
                       .alreadyStarted(.starting))
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre2PatchInfo, fram: libre2FRAM(state: 3, patchInfo: libre2PatchInfo), sensorUID: sensorUID),
                       .alreadyStarted(.ready))
        XCTAssertTrue(LibreSensorActivation.isStarted(.starting))
        XCTAssertTrue(LibreSensorActivation.isStarted(.ready))
        XCTAssertFalse(LibreSensorActivation.isStarted(.notYetStarted))
        XCTAssertFalse(LibreSensorActivation.isStarted(.expired))
    }

    func testAMisreadStateSendsNothing() {
        // Plain FRAM read as a Libre 2 decrypts to garbage, so its header crc fails.
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre2PatchInfo, fram: plainFRAM(state: 1), sensorUID: sensorUID),
                       .unsupported(.unreadable))
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre1PatchInfo, fram: Data(repeating: 0, count: 100), sensorUID: sensorUID),
                       .unsupported(.unreadable))
    }

    func testSensorsThatNeedAbbottsCodeAreRefused() {
        let gen2 = Data([0x9D, 0x08, 0x39, 0x01, 0x00, 0x00])
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: gen2, fram: libre2FRAM(state: 1, patchInfo: gen2), sensorUID: sensorUID),
                       .unsupported(.libre2Gen2))
        let us14 = Data([0xE5, 0x00, 0x03, 0x02, 0x00, 0x00])
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: us14, fram: plainFRAM(state: 1), sensorUID: sensorUID), .unsupported(.libreUS14Day))
        let pro = Data([0x70, 0x00, 0x10, 0x00, 0x00, 0x00])
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: pro, fram: plainFRAM(state: 1), sensorUID: sensorUID), .unsupported(.librePro))
        let libre3 = Data(repeating: 0xA5, count: 24)
        XCTAssertTrue(LibreSensorActivation.isLibre3(patchInfo: libre3))
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: libre3, fram: plainFRAM(state: 1), sensorUID: sensorUID), .unsupported(.libre3))
        let unknown = Data([0x2C, 0x0A, 0x3A, 0x02, 0x00, 0x00])
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: unknown, fram: plainFRAM(state: 1), sensorUID: sensorUID), .unsupported(.unknownType))
        XCTAssertEqual(LibreSensorActivation.plan(patchInfo: Data(), fram: plainFRAM(state: 1), sensorUID: sensorUID), .unsupported(.unknownType))
    }

    func testActivationIsOfferedOnLibreReaderScreensOnly() {
        XCTAssertTrue(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.Libre2Type))
        XCTAssertTrue(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.MiaoMiaoType))
        XCTAssertTrue(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.BubbleType))
        XCTAssertFalse(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.Libre3Type))
        XCTAssertFalse(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.DexcomType))
        XCTAssertFalse(BluetoothPeripheralDetailState.supportsLibreSensorActivation(.Sibionics2Type))
        for reason in [LibreSensorActivation.Unsupported.libre3, .libre2Gen2, .libreUS14Day, .librePro, .unknownType, .unreadable] {
            XCTAssertFalse(BluetoothPeripheralDetailState.libreActivationMessage(for: reason).isEmpty)
        }
    }
}

final class Libre2LinkSummaryTests: XCTestCase {
    func testSummaryNamesWhyTheLinkEnded() {
        XCTAssertEqual(Libre2LinkSummary.streamTimeout, 150)
        XCTAssertEqual(Libre2LinkSummary.reconnectDelayAfterOwnHangUp, 5)
        let watchdog = Libre2LinkSummary(endedByWatchdog: true, error: nil, connectedSeconds: 612.4, frames: 8, lastFrameSecondsAgo: 151.9)
        XCTAssertEqual(watchdog.description, "reason=no frame for 150 s, lasted=612 s, frames=8, lastFrame=151 s ago")
        let lost = Libre2LinkSummary(endedByWatchdog: false, error: "The connection has timed out unexpectedly.",
                                     connectedSeconds: 2, frames: 0, lastFrameSecondsAgo: nil)
        XCTAssertEqual(lost.description, "reason=lost (The connection has timed out unexpectedly.), lasted=2 s, frames=0, lastFrame=none")
        XCTAssertEqual(Libre2LinkSummary(endedByWatchdog: false, error: nil, connectedSeconds: 30, frames: 1, lastFrameSecondsAgo: 0).reason,
                       "closed by the app")
    }
}

/// Numbers come from `tools/libre2_sensor_health_reference.py` (Python port of `Libre2SensorHealth`).
final class Libre2SensorHealthTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let libre2MaximumMinutes = 20880 // 14.5 days

    /// Records each step and returns the status after it, like the reference's `run`.
    private func statuses(
        _ steps: [(seconds: Double, outcome: Libre2FrameOutcome, minutes: Int?)],
        maximum: Int? = 20880
    ) -> [Libre2SensorStatus] {
        var health = Libre2SensorHealth()
        return steps.map { step in
            let now = t0.addingTimeInterval(step.seconds)
            health.record(step.outcome, sensorTimeInMinutes: step.minutes, at: now)
            return health.status(at: now, maximumSensorTimeInMinutes: maximum)
        }
    }

    func testNothingReceivedIsUnknown() {
        XCTAssertEqual(Libre2SensorHealth().status(at: t0, maximumSensorTimeInMinutes: libre2MaximumMinutes), .unknown)
    }

    func testWarmUpGapsAreNotErrors() {
        let steps = (0..<5).map { (seconds: Double(60 * $0), outcome: Libre2FrameOutcome.noCurrentValue, minutes: Optional(5 + $0)) }
        XCTAssertEqual(statuses(steps), [.warmingUp, .warmingUp, .warmingUp, .warmingUp, .warmingUp])
    }

    func testThirdFrameWithoutValueIsAnErrorAndAValidReadingClearsIt() {
        XCTAssertEqual(
            statuses([(0, .valid, 3000), (60, .noCurrentValue, 3001), (120, .noCurrentValue, 3002), (180, .noCurrentValue, 3003), (240, .valid, 3004)]),
            [.ok, .ok, .ok, .sensorError, .ok]
        )
    }

    func testReplaceSensorIsSuggestedOnceTheEpisodeLastedTenMinutes() {
        let steps = (0..<12).map { (seconds: Double(60 * $0), outcome: Libre2FrameOutcome.noCurrentValue, minutes: Optional(3000 + $0)) }
        XCTAssertEqual(
            statuses(steps),
            [.unknown, .unknown, .sensorError, .sensorError, .sensorError, .sensorError, .sensorError, .sensorError, .sensorError, .sensorError,
             .replaceSensor, .replaceSensor]
        )
    }

    func testPauseOfTenMinutesBetweenErrorFramesStartsANewEpisode() {
        XCTAssertEqual(
            statuses([(0, .valid, 3000), (60, .implausibleValue, 3001), (120, .implausibleValue, 3002), (180, .implausibleValue, 3003), (880, .implausibleValue, 3014)]),
            [.ok, .ok, .ok, .sensorError, .ok]
        )
    }

    func testRepeatedValuesCountAsErrorFrames() {
        XCTAssertEqual(
            statuses([(0, .valid, 3000), (60, .repeatedValues, 3001), (120, .repeatedValues, 3002), (180, .repeatedValues, 3003)]),
            [.ok, .ok, .ok, .sensorError]
        )
    }

    func testThreeUndecryptableFramesAskForAScanAndADecryptableFrameClearsIt() {
        XCTAssertEqual(
            statuses([(0, .valid, 3000), (60, .undecryptable, nil), (120, .undecryptable, nil), (180, .undecryptable, nil), (240, .valid, 3004)]),
            [.ok, .ok, .ok, .scanSensor, .ok]
        )
    }

    func testFrameThatDecryptsResetsTheUndecryptableCount() {
        XCTAssertEqual(
            statuses([(0, .valid, 3000), (60, .undecryptable, nil), (120, .undecryptable, nil), (180, .noCurrentValue, 3003), (240, .undecryptable, nil), (300, .undecryptable, nil)]),
            [.ok, .ok, .ok, .ok, .ok, .ok]
        )
    }

    func testAnErrorIsHiddenOnceTheLastPacketIsTenMinutesOld() {
        var health = Libre2SensorHealth()
        for step in [(0.0, Libre2FrameOutcome.valid, 3000), (60, .noCurrentValue, 3001), (120, .noCurrentValue, 3002), (180, .noCurrentValue, 3003)] {
            health.record(step.1, sensorTimeInMinutes: step.2, at: t0.addingTimeInterval(step.0))
        }
        XCTAssertEqual(health.status(at: t0.addingTimeInterval(779), maximumSensorTimeInMinutes: libre2MaximumMinutes), .sensorError)
        XCTAssertEqual(health.status(at: t0.addingTimeInterval(780), maximumSensorTimeInMinutes: libre2MaximumMinutes), .noSignal)
        XCTAssertEqual(health.status(at: t0.addingTimeInterval(5000), maximumSensorTimeInMinutes: libre2MaximumMinutes), .noSignal)
    }

    func testSensorEndsAtItsMaximumAge() {
        XCTAssertEqual(
            statuses([(0, .valid, 20879), (60, .valid, 20880), (120, .noCurrentValue, 20881)]),
            [.ok, .ended, .ended]
        )
    }

    func testUnknownMaximumAgeNeverEndsTheSensor() {
        XCTAssertEqual(statuses([(0, .valid, 99999)], maximum: nil), [.ok])
    }

    func testValidFramesInsideTheWarmUpWindowSayWarmingUp() {
        XCTAssertEqual(statuses([(0, .valid, 59), (60, .valid, 60)]), [.warmingUp, .ok])
    }

    func testErrorFramesWithoutAnyValidReadingStayUnknownUntilThreeOfThem() {
        XCTAssertEqual(statuses([(0, .noCurrentValue, 3000), (60, .noCurrentValue, 3001)]), [.unknown, .unknown])
    }

    func testSeverityOfEachStatus() {
        XCTAssertEqual(Libre2SensorStatus.ok.severity, .okay)
        XCTAssertEqual(Libre2SensorStatus.warmingUp.severity, .warmup)
        XCTAssertEqual(Libre2SensorStatus.scanSensor.severity, .warning)
        XCTAssertEqual(Libre2SensorStatus.sensorError.severity, .warning)
        XCTAssertEqual(Libre2SensorStatus.replaceSensor.severity, .error)
        XCTAssertEqual(Libre2SensorStatus.ended.severity, .error)
        XCTAssertEqual(Libre2SensorStatus.noSignal.severity, .waiting)
        XCTAssertEqual(Libre2SensorStatus.unknown.severity, .waiting)
        // only these two are reported to the app's sensor health banner, and never as a terminal failure
        XCTAssertEqual(Libre2SensorStatus.allCases.filter { $0.isSensorProblem }, [.sensorError, .replaceSensor])
    }
}

final class Libre2ConnectionRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testNothingIsDoneWhileConnected() {
        XCTAssertFalse(Libre2ConnectionRefresh.isDue(isConnected: true, lastAttempt: nil, now: now))
    }

    func testFirstAttemptIsDueAtOnce() {
        XCTAssertTrue(Libre2ConnectionRefresh.isDue(isConnected: false, lastAttempt: nil, now: now))
    }

    func testAnAttemptIsNotRepeatedWithinAMinute() {
        XCTAssertEqual(Libre2ConnectionRefresh.minimumInterval, 60)
        XCTAssertFalse(Libre2ConnectionRefresh.isDue(isConnected: false, lastAttempt: now.addingTimeInterval(-59), now: now))
        XCTAssertTrue(Libre2ConnectionRefresh.isDue(isConnected: false, lastAttempt: now.addingTimeInterval(-60), now: now))
    }
}

final class Libre2DeviceStatusTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "Libre2DeviceStatusTests")
        defaults.removePersistentDomain(forName: "Libre2DeviceStatusTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "Libre2DeviceStatusTests")
        super.tearDown()
    }

    func testLastLinkProblemIsKeptPerAddressUntilCleared() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(Libre2DeviceStatus.lastLinkProblem(for: "aa", userDefaults: defaults))

        Libre2DeviceStatus.setLastLinkProblem(.noFrames, at: at, for: "aa", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.lastLinkProblem(for: "AA", userDefaults: defaults)?.problem, .noFrames)
        XCTAssertEqual(Libre2DeviceStatus.lastLinkProblem(for: "aa", userDefaults: defaults)?.date, at)
        XCTAssertNil(Libre2DeviceStatus.lastLinkProblem(for: "bb", userDefaults: defaults))

        Libre2DeviceStatus.setLastLinkProblem(.lost("timed out"), at: at, for: "aa", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.lastLinkProblem(for: "aa", userDefaults: defaults)?.problem, .lost("timed out"))

        Libre2DeviceStatus.setLastLinkProblem(nil, for: "aa", userDefaults: defaults)
        XCTAssertNil(Libre2DeviceStatus.lastLinkProblem(for: "aa", userDefaults: defaults))
    }

    func testOnlyALinkWithoutFramesOrEndedByTheWatchdogIsAProblem() {
        let watchdog = Libre2LinkSummary(endedByWatchdog: true, error: nil, connectedSeconds: 612, frames: 8, lastFrameSecondsAgo: 151)
        XCTAssertEqual(watchdog.problem, .noFrames)

        let lostWithoutFrames = Libre2LinkSummary(endedByWatchdog: false, error: "The connection has timed out unexpectedly.", connectedSeconds: 2, frames: 0, lastFrameSecondsAgo: nil)
        XCTAssertEqual(lostWithoutFrames.problem, .lost("The connection has timed out unexpectedly."))

        // the sensor drops a link that has delivered frames now and then: not a problem
        let lostAfterFrames = Libre2LinkSummary(endedByWatchdog: false, error: "The connection has timed out unexpectedly.", connectedSeconds: 900, frames: 14, lastFrameSecondsAgo: 20)
        XCTAssertNil(lostAfterFrames.problem)
        XCTAssertNil(Libre2LinkSummary(endedByWatchdog: false, error: nil, connectedSeconds: 30, frames: 0, lastFrameSecondsAgo: nil).problem)
    }

    func testSensorStatusSurvivesARelaunch() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(Libre2DeviceStatus.sensorStatus(for: "aa", userDefaults: defaults))
        Libre2DeviceStatus.setSensorStatus(.replaceSensor, at: at, for: "aa", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.sensorStatus(for: "aa", userDefaults: defaults)?.status, .replaceSensor)
        XCTAssertEqual(Libre2DeviceStatus.sensorStatus(for: "aa", userDefaults: defaults)?.date, at)
        Libre2DeviceStatus.setSensorStatus(nil, for: "aa", userDefaults: defaults)
        XCTAssertNil(Libre2DeviceStatus.sensorStatus(for: "aa", userDefaults: defaults))
    }

    /// A status is written only when it changes, so a restarted screen must not show "OK" for a sensor whose newest packet is hours old.
    func testRestoredStatusBecomesNoSignalWhenThePacketsStopped() {
        let statusAt = Date(timeIntervalSince1970: 1_800_000_000)
        Libre2DeviceStatus.setSensorStatus(.ok, at: statusAt, for: "aa", userDefaults: defaults)
        Libre2DeviceStatus.setLastPacket(statusAt.addingTimeInterval(7_200), for: "aa", userDefaults: defaults)

        // 599 s after the newest packet it is still current, 600 s after it is not
        let fresh = Libre2DeviceStatus.restoredSensorStatus(for: "aa", at: statusAt.addingTimeInterval(7_200 + 599), userDefaults: defaults)
        XCTAssertEqual(fresh?.status, .ok)
        XCTAssertEqual(fresh?.date, statusAt.addingTimeInterval(7_200))

        let stale = Libre2DeviceStatus.restoredSensorStatus(for: "aa", at: statusAt.addingTimeInterval(7_200 + 600), userDefaults: defaults)
        XCTAssertEqual(stale?.status, .noSignal)
        XCTAssertEqual(stale?.date, statusAt.addingTimeInterval(7_200))

        // an error that was current at the last packet is no longer shown as current either
        Libre2DeviceStatus.setSensorStatus(.sensorError, at: statusAt, for: "aa", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.restoredSensorStatus(for: "aa", at: statusAt.addingTimeInterval(7_200 + 3_600), userDefaults: defaults)?.status, .noSignal)

        // a finished sensor stays finished, and without a stored packet time the status time stands in for it
        Libre2DeviceStatus.setSensorStatus(.ended, at: statusAt, for: "bb", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.restoredSensorStatus(for: "bb", at: statusAt.addingTimeInterval(86_400), userDefaults: defaults)?.status, .ended)
        Libre2DeviceStatus.setSensorStatus(.warmingUp, at: statusAt, for: "cc", userDefaults: defaults)
        XCTAssertEqual(Libre2DeviceStatus.restoredSensorStatus(for: "cc", at: statusAt.addingTimeInterval(60), userDefaults: defaults)?.status, .warmingUp)
        XCTAssertEqual(Libre2DeviceStatus.restoredSensorStatus(for: "cc", at: statusAt.addingTimeInterval(600), userDefaults: defaults)?.status, .noSignal)

        // a new sensor clears the packet time with the status
        Libre2DeviceStatus.setSensorStatus(nil, for: "aa", userDefaults: defaults)
        XCTAssertNil(Libre2DeviceStatus.restoredSensorStatus(for: "aa", at: statusAt, userDefaults: defaults))
    }
}

/// The frame outcome is what the sensor status is built from, so the parser has to name each way a frame can have no usable value.
final class Libre2FrameOutcomeTests: XCTestCase {
    private let keys = ["previousRawGlucoseValues", "previousRawTemperatureValues", "previousTemperatureAdjustmentValues"]
    private var saved = [String: Any]()

    override func setUp() {
        super.setUp()
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    /// 46 decrypted bytes: bits 0...13 of the first four hold the newest raw value (`LibreCalibrationInfo.readBits`), bytes 40 and 41 the sensor age.
    private func frame(newestRaw: UInt16, ageMinutes: UInt16) -> Data {
        var bytes = [UInt8](repeating: 0, count: 46)
        bytes[0] = UInt8(newestRaw & 0xFF)
        bytes[1] = UInt8((newestRaw >> 8) & 0x3F)
        bytes[40] = UInt8(ageMinutes & 0xFF)
        bytes[41] = UInt8(ageMinutes >> 8)
        return Data(bytes)
    }

    func testFrameWithoutACurrentValueIsNamedAsSuch() {
        let parsed = Libre2BLEUtilities.parseBLEData(frame(newestRaw: 0, ageMinutes: 5000), libre1DerivedAlgorithmParameters: nil, newestReadingDate: Date())
        XCTAssertEqual(parsed.outcome, .noCurrentValue)
        XCTAssertTrue(parsed.bleGlucose.isEmpty)
        XCTAssertEqual(parsed.sensorTimeInMinutes, 5000)
    }

    func testFrameWithAValueIsValid() {
        let parsed = Libre2BLEUtilities.parseBLEData(frame(newestRaw: 100, ageMinutes: 5000), libre1DerivedAlgorithmParameters: nil, newestReadingDate: Date())
        XCTAssertEqual(parsed.outcome, .valid)
        XCTAssertFalse(parsed.bleGlucose.isEmpty)
    }

    func testImplausibleRawValueIsNamedAsSuch() {
        // 16383 is the largest 14-bit value, far above the 3000 mg/dL limit once converted
        let parsed = Libre2BLEUtilities.parseBLEData(frame(newestRaw: 16383, ageMinutes: 5000), libre1DerivedAlgorithmParameters: nil, newestReadingDate: Date())
        XCTAssertEqual(parsed.outcome, .implausibleValue)
        XCTAssertTrue(parsed.bleGlucose.isEmpty)
    }

    func testFiveEqualValuesAgainstTheStoredHistoryAreRepeatedValues() {
        let first = Libre2BLEUtilities.parseBLEData(frame(newestRaw: 100, ageMinutes: 5000), libre1DerivedAlgorithmParameters: nil, newestReadingDate: Date())
        Libre2BLEUtilities.commitRawValueHistory(from: first)
        let second = Libre2BLEUtilities.parseBLEData(frame(newestRaw: 100, ageMinutes: 5001), libre1DerivedAlgorithmParameters: nil, newestReadingDate: Date())
        XCTAssertEqual(second.outcome, .repeatedValues)
        XCTAssertTrue(second.bleGlucose.isEmpty)
    }
}

/// `Libre2SensorIdentity`: names from the trace of 10 Dec 2026 (the sensor that ended advertised `E0315D31863B`, its replacement `E0315D7E3586`); the
/// expected values come from `tools/libre2_sensor_identity_reference.py`.
final class Libre2SensorIdentityTests: XCTestCase {

    private func belongsToAnother(stored: String?, scanned: String?, mac: Bool) -> Bool {
        Libre2SensorIdentity.storedPeripheralBelongsToAnotherSensor(storedName: stored, scannedName: scanned, usesMacAddressAsBluetoothName: mac)
    }

    func testReplacedMacNamedSensorBelongsToAnotherSensor() {
        XCTAssertTrue(belongsToAnother(stored: "E0315D31863B", scanned: "E0315D7E3586", mac: true))
    }

    func testSameMacNamedSensorDoesNot() {
        XCTAssertFalse(belongsToAnother(stored: "E0315D7E3586", scanned: "E0315D7E3586", mac: true))
    }

    func testMacNamesAreComparedWithoutRegardToCase() {
        XCTAssertFalse(belongsToAnother(stored: "e0315d7e3586", scanned: "E0315D7E3586", mac: true))
    }

    func testLegacySensorWithOtherFirstSerialCharacterIsTheSameSensor() {
        XCTAssertFalse(belongsToAnother(stored: "ABBOTT3AB1234567", scanned: "ABBOTT0AB1234567", mac: false))
    }

    func testLegacySensorWithOtherSerialNumberIsAnotherSensor() {
        XCTAssertTrue(belongsToAnother(stored: "ABBOTT3AB1234567", scanned: "ABBOTT3AB7654321", mac: false))
    }

    func testLegacyNamesAreComparedWithoutRegardToCase() {
        XCTAssertFalse(belongsToAnother(stored: "abbott3ab1234567", scanned: "ABBOTT3AB1234567", mac: false))
    }

    func testLegacyEntryScannedWithMacNamedSensorIsAnotherSensor() {
        XCTAssertTrue(belongsToAnother(stored: "ABBOTT3AB1234567", scanned: "E0315D7E3586", mac: true))
    }

    func testMacNamedEntryScannedWithLegacySensorIsAnotherSensor() {
        XCTAssertTrue(belongsToAnother(stored: "E0315D7E3586", scanned: "ABBOTT3AB1234567", mac: false))
    }

    func testNothingIsDroppedWithoutAStoredOrScannedName() {
        XCTAssertFalse(belongsToAnother(stored: nil, scanned: "E0315D7E3586", mac: true))
        XCTAssertFalse(belongsToAnother(stored: "", scanned: "E0315D7E3586", mac: true))
        XCTAssertFalse(belongsToAnother(stored: "E0315D7E3586", scanned: nil, mac: true))
        XCTAssertFalse(belongsToAnother(stored: "E0315D7E3586", scanned: "", mac: false))
    }
}

final class Libre2NFCScanGateTests: XCTestCase {
    func testScanWaitsForBluetoothStateAndHoldsBluetoothBack() {
        let gate = Libre2NFCScanGate()

        // a new transmitter: the permission prompt of a first use may still be open, so NFC does not start yet
        XCTAssertFalse(gate.requestScan())
        XCTAssertTrue(gate.holdsBluetoothBack)

        XCTAssertTrue(gate.bluetoothStateDidBecomeKnown())
        XCTAssertTrue(gate.holdsBluetoothBack)

        gate.finishScan()
        XCTAssertFalse(gate.holdsBluetoothBack)
    }

    func testScanStartsAtOnceWhenBluetoothStateIsKnown() {
        let gate = Libre2NFCScanGate()

        XCTAssertFalse(gate.bluetoothStateDidBecomeKnown())
        XCTAssertFalse(gate.holdsBluetoothBack)

        XCTAssertTrue(gate.requestScan())
        XCTAssertTrue(gate.holdsBluetoothBack)
    }

    func testOneNFCSessionPerTransmitter() {
        let gate = Libre2NFCScanGate()

        XCTAssertFalse(gate.requestScan())
        XCTAssertFalse(gate.requestScan())
        XCTAssertTrue(gate.bluetoothStateDidBecomeKnown())
        XCTAssertFalse(gate.requestScan())
        XCTAssertFalse(gate.bluetoothStateDidBecomeKnown())

        gate.finishScan()
        XCTAssertFalse(gate.requestScan())
        XCTAssertFalse(gate.bluetoothStateDidBecomeKnown())
        XCTAssertFalse(gate.holdsBluetoothBack)
    }

    func testReconnectWithoutAScanIsNeverHeldBack() {
        let gate = Libre2NFCScanGate()

        XCTAssertFalse(gate.bluetoothStateDidBecomeKnown())
        XCTAssertFalse(gate.bluetoothStateDidBecomeKnown())
        XCTAssertFalse(gate.holdsBluetoothBack)
    }
}
