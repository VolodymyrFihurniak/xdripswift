//
//  CGMG5SensorSessionDetectionTests.swift
//  xdripTests
//
//  Created by Paul Plant on 14/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
@testable import xdrip

final class CGMG5SensorSessionDetectionTests: XCTestCase {
    private let sensorStartDate = Date(timeIntervalSince1970: 1_800_000_000)

    func testReportsSessionWhenInternalSensorIsMissingEvenIfDateWasAlreadyPersisted() {
        XCTAssertTrue(shouldReport(activeSensorStartDate: nil))
    }

    func testDoesNotReportMatchingInternalSession() {
        XCTAssertFalse(shouldReport(activeSensorStartDate: sensorStartDate))
    }

    func testDoesNotReportDifferenceWithinTolerance() {
        XCTAssertFalse(shouldReport(activeSensorStartDate: sensorStartDate.addingTimeInterval(15)))
        XCTAssertFalse(shouldReport(activeSensorStartDate: sensorStartDate.addingTimeInterval(-15)))
    }

    func testReportsDifferenceBeyondToleranceInEitherDirection() {
        XCTAssertTrue(shouldReport(activeSensorStartDate: sensorStartDate.addingTimeInterval(16)))
        XCTAssertTrue(shouldReport(activeSensorStartDate: sensorStartDate.addingTimeInterval(-16)))
    }

    func testReportsSameTransmitterSessionAgainAfterInternalSensorIsStopped() {
        XCTAssertTrue(shouldReport(activeSensorStartDate: nil))
        XCTAssertTrue(shouldReport(activeSensorStartDate: nil))
    }

    func testReportsMatchingSessionConfirmationOnlyOnce() {
        XCTAssertTrue(shouldReportConfirmation(reportedSensorStartDate: nil))
        XCTAssertFalse(shouldReportConfirmation(reportedSensorStartDate: sensorStartDate))
        XCTAssertFalse(shouldReportConfirmation(reportedSensorStartDate: sensorStartDate.addingTimeInterval(15)))
    }

    func testReportsConfirmationForDifferentSession() {
        XCTAssertTrue(shouldReportConfirmation(reportedSensorStartDate: sensorStartDate.addingTimeInterval(16)))
    }

    func testFirstValueIsAvailableOnlyForSecondStageOfSameSession() {
        var policy = DexcomG6InitialCalibrationPolicy()
        _ = policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        policy.calibrationSubmitted(valueInMgDl: 123, enteredAt: sensorStartDate)
        XCTAssertNil(policy.secondCalibrationPrefill)
        _ = policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        XCTAssertEqual(policy.secondCalibrationPrefill?.valueInMgDl, 123)
        XCTAssertEqual(policy.secondCalibrationPrefill?.enteredAt, sensorStartDate)
        XCTAssertTrue(policy.hasPendingPrompt)
        // Editing and confirming the second value must not replace the stored first value.
        policy.calibrationSubmitted(valueInMgDl: 128)
        XCTAssertEqual(policy.secondCalibrationPrefill?.valueInMgDl, 123)
        XCTAssertFalse(policy.hasPendingPrompt)
    }

    func testPrefillDoesNotLeakIntoAnotherSessionOrSurviveCompletedCalibration() {
        var policy = DexcomG6InitialCalibrationPolicy()
        _ = policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        policy.calibrationSubmitted(valueInMgDl: 123)
        _ = policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate.addingTimeInterval(86400))
        XCTAssertNil(policy.secondCalibrationPrefill)
        _ = policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        policy.calibrationSubmitted(valueInMgDl: 123)
        _ = policy.update(state: .okay, sensorStartDate: sensorStartDate)
        _ = policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        XCTAssertNil(policy.secondCalibrationPrefill)
    }

    func testAdoptedSecondStageHasNoInventedFirstValue() {
        var policy = DexcomG6InitialCalibrationPolicy()
        _ = policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        XCTAssertNil(policy.secondCalibrationPrefill)
        XCTAssertTrue(policy.hasPendingPrompt)
    }

    @MainActor func testPrefilledCalibrationRemainsEditableAndRequiresExplicitSubmission() {
        let state = RootTabStateModel()
        var submittedValue: String?
        state.presentTextInput(title: "Calibration (2/2)", placeholder: "...", usesDecimalKeyboard: false,
                               initialText: "123", message: "Previous calibration") { submittedValue = $0 }
        XCTAssertEqual(state.textInput, "123")
        XCTAssertNil(submittedValue)
        state.textInput = "128"
        state.textInputRequest?.action(state.textInput)
        XCTAssertEqual(submittedValue, "128")
        state.presentTextInput(title: "Calibration", placeholder: "...", usesDecimalKeyboard: false) { _ in }
        XCTAssertEqual(state.textInput, "")
        XCTAssertNil(state.textInputRequest?.message)
    }

    func testSessionCounterSurvivesWallClockDriftWithoutReportingNewSensor() throws {
        let identity = sessionIdentity()
        for drift in [-3600.0, -16.0, 16.0, 3600.0] {
            let clock = try sessionClock(now: sensorStartDate.addingTimeInterval(80_000 + drift))
            let reconstructed = try XCTUnwrap(clock.sensorStartDate)
            XCTAssertTrue(CGMG5Transmitter.shouldReportDetectedSensor(activeSensorStartDate: sensorStartDate, receivedSensorStartDate: reconstructed))
            let resolved = try XCTUnwrap(identity.resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: sensorStartDate))
            XCTAssertEqual(resolved, sensorStartDate)
            XCTAssertFalse(CGMG5Transmitter.shouldReportDetectedSensor(activeSensorStartDate: sensorStartDate, receivedSensorStartDate: resolved))
        }
    }

    func testSessionIdentitySurvivesRelaunch() throws {
        let persisted = try JSONEncoder().encode(sessionIdentity())
        let restored = try JSONDecoder().decode(DexcomSensorSessionIdentity.self, from: persisted)
        let clock = try sessionClock(now: sensorStartDate.addingTimeInterval(83_600))
        XCTAssertEqual(restored.resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: sensorStartDate), sensorStartDate)
    }

    func testDifferentTransmitterOrCounterCannotPreserveSession() throws {
        let identity = sessionIdentity()
        let clock = try sessionClock()
        XCTAssertNil(identity.resolvedStartDate(transmitterID: "8OTHER", clock: clock, activeStartDate: sensorStartDate))
        let replacement = try sessionClock(startCounter: 90_000)
        XCTAssertNil(identity.resolvedStartDate(transmitterID: "8ATEST", clock: replacement, activeStartDate: sensorStartDate))
        XCTAssertTrue(CGMG5Transmitter.shouldReportDetectedSensor(activeSensorStartDate: sensorStartDate, receivedSensorStartDate: try XCTUnwrap(replacement.sensorStartDate)))
    }

    func testBackwardsTransmitterClockCannotReuseIdentityEvenWithSameCounter() throws {
        // Covers an observed transmitter reset/Anubis restart and an out-of-order old clock.
        let restarted = try sessionClock(transmitterTime: 90_000)
        XCTAssertFalse(sessionIdentity().matches(transmitterID: "8ATEST", clock: restarted))
        XCTAssertNil(sessionIdentity().resolvedStartDate(transmitterID: "8ATEST", clock: restarted, activeStartDate: sensorStartDate))
    }

    func testStoppedOrReplacedInternalSessionCannotReuseIdentity() throws {
        let clock = try sessionClock()
        XCTAssertNil(sessionIdentity().resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: nil))
        XCTAssertNil(sessionIdentity().resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: sensorStartDate.addingTimeInterval(1)))
    }

    func testIncompleteAndSentinelClockUseLegacyDateFallback() throws {
        for counter: UInt32 in [0, UInt32.max, 100_001] {
            let clock = try sessionClock(startCounter: counter)
            XCTAssertNil(clock.sensorStartCounter)
            XCTAssertNil(sessionIdentity().resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: sensorStartDate))
        }
        let shortClock = try XCTUnwrap(DexcomTransmitterTimeRxMessage(data: Data([0x25, 0, 1, 0, 0, 0])))
        XCTAssertNil(shortClock.sensorStartCounter)
        XCTAssertNil(shortClock.sensorStartDate)
    }

    func testStableSessionDatePreservesNoCodeCalibrationProgress() throws {
        var policy = DexcomG6InitialCalibrationPolicy()
        _ = policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate)
        policy.calibrationSubmitted(valueInMgDl: 123, enteredAt: sensorStartDate)
        let clock = try sessionClock(now: sensorStartDate.addingTimeInterval(83_600))
        let resolved = try XCTUnwrap(sessionIdentity().resolvedStartDate(transmitterID: "8ATEST", clock: clock, activeStartDate: sensorStartDate))
        _ = policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: resolved)
        XCTAssertEqual(policy.secondCalibrationPrefill?.valueInMgDl, 123)
    }

    func testSessionIdentityIsExcludedFromPortableBackups() {
        XCTAssertFalse(BackupService.isPortableSetting(UserDefaults.Key.dexcomSensorSessionIdentityData.rawValue))
    }

    private func sessionIdentity() -> DexcomSensorSessionIdentity {
        DexcomSensorSessionIdentity(transmitterID: "8ATEST", startCounter: 20_000, lastTransmitterTime: 100_000, activeSensorStartDate: sensorStartDate)
    }

    private func sessionClock(transmitterTime: UInt32 = 100_000, startCounter: UInt32 = 20_000, now: Date? = nil) throws -> DexcomTransmitterTimeRxMessage {
        var data = Data([0x25, 0])
        for value in [transmitterTime, startCounter] {
            for index in 0..<4 { data.append(UInt8((value >> (8 * index)) & 0xff)) }
        }
        return try XCTUnwrap(DexcomTransmitterTimeRxMessage(data: data, receivedAt: now ?? sensorStartDate.addingTimeInterval(80_000)))
    }

    private func shouldReport(activeSensorStartDate: Date?) -> Bool {
        CGMG5Transmitter.shouldReportDetectedSensor(
            activeSensorStartDate: activeSensorStartDate,
            receivedSensorStartDate: sensorStartDate
        )
    }

    func testNativeG6CanEnterCalibrationBeforeAnyGlucoseReading() {
        XCTAssertTrue(DexcomG6InitialCalibrationPolicy.canEnterCalibration(canCalibrate: true, hasReading: false, isNativeG6: true))
        XCTAssertFalse(DexcomG6InitialCalibrationPolicy.canEnterCalibration(canCalibrate: false, hasReading: false, isNativeG6: true))
        XCTAssertFalse(DexcomG6InitialCalibrationPolicy.canEnterCalibration(canCalibrate: true, hasReading: false, isNativeG6: false))
        XCTAssertTrue(DexcomG6InitialCalibrationPolicy.canEnterCalibration(canCalibrate: true, hasReading: true, isNativeG6: false))
    }

    func testNoCodeWarmupDoesNotPromptUntilTransmitterRequestsCalibration() {
        var policy = DexcomG6InitialCalibrationPolicy()
        XCTAssertFalse(policy.update(state: .SensorWarmup, sensorStartDate: sensorStartDate))
        XCTAssertTrue(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertTrue(policy.matches(sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
    }

    func testSecondCalibrationGetsItsOwnPromptWithoutRepeatingEveryPacket() {
        var policy = DexcomG6InitialCalibrationPolicy()
        XCTAssertTrue(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertTrue(policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.update(state: .okay, sensorStartDate: sensorStartDate))
        XCTAssertNil(policy.requiredState)
        XCTAssertFalse(policy.matches(sensorStartDate: sensorStartDate))
    }

    func testSubmittingFirstCalibrationDoesNotReopenPromptForRepeatedFirstState() {
        var policy = DexcomG6InitialCalibrationPolicy()
        XCTAssertTrue(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertTrue(policy.hasPendingPrompt)
        policy.calibrationSubmitted()
        XCTAssertFalse(policy.hasPendingPrompt)
        XCTAssertFalse(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.hasPendingPrompt)
        XCTAssertTrue(policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertTrue(policy.hasPendingPrompt)
    }

    func testAdoptingRunningSessionDoesNotRequestInitialCalibration() {
        var policy = DexcomG6InitialCalibrationPolicy()
        let existingStartDate = sensorStartDate.addingTimeInterval(-86400)
        XCTAssertFalse(policy.update(state: .okay, sensorStartDate: existingStartDate))
        XCTAssertNil(policy.requiredState)
        // Routine calibration requests are outside this initial-calibration prompt.
        XCTAssertFalse(policy.update(state: .needsCalibration, sensorStartDate: existingStartDate))
        XCTAssertNil(policy.requiredState)
    }

    func testAdoptingSessionThatReallyNeedsSecondCalibrationPrompts() {
        var policy = DexcomG6InitialCalibrationPolicy()
        XCTAssertTrue(policy.update(state: .SecondofTwoBGsNeeded, sensorStartDate: sensorStartDate.addingTimeInterval(-86400)))
        XCTAssertFalse(policy.matches(sensorStartDate: sensorStartDate))
    }

    func testNewSessionCanPromptAgainAndStoppedSessionInvalidatesEntry() {
        var policy = DexcomG6InitialCalibrationPolicy()
        XCTAssertTrue(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: sensorStartDate.addingTimeInterval(1)))
        let nextSession = sensorStartDate.addingTimeInterval(86400)
        XCTAssertTrue(policy.update(state: .FirstofTwoBGsNeeded, sensorStartDate: nextSession))
        XCTAssertFalse(policy.matches(sensorStartDate: sensorStartDate))
        XCTAssertFalse(policy.update(state: .SessionStopped, sensorStartDate: nextSession))
        XCTAssertNil(policy.requiredState)
    }

    private func shouldReportConfirmation(reportedSensorStartDate: Date?) -> Bool {
        CGMG5Transmitter.shouldReportConfirmedSensorSession(
            reportedSensorStartDate: reportedSensorStartDate,
            receivedSensorStartDate: sensorStartDate
        )
    }
}

/// The preemptive session restart of the Dexcom G6 ("time travel", xDrip+). Every number comes from tools/dexcom_g6_restart_reference.py,
/// a Python port of the frame layout, the CRC-16/XMODEM and the arithmetic. The constants and the command order are xDrip+'s.
final class DexcomG6PreemptiveRestartTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensorStartDate = Date(timeIntervalSince1970: 1_799_000_000)
    private let transmitterID = "8ABCDE"
    private let suiteName = "DexcomG6PreemptiveRestartTests"
    private var userDefaults: UserDefaults!

    /// the transmitter was activated 40 days before `now`
    private var transmitterStartDate: Date { now.addingTimeInterval(-40 * 86_400) }

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: suiteName)
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        super.tearDown()
    }

    // MARK: constants

    func testRewindsAndRequestedStart() {
        XCTAssertEqual(DexcomG6PreemptiveRestart.standardRewind, 6_600)
        XCTAssertEqual(DexcomG6PreemptiveRestart.extendedRewind, 266_400)
        XCTAssertEqual(DexcomG6PreemptiveRestart.requestedStartDate(now: now, extended: false).timeIntervalSince1970, 1_799_993_400)
        XCTAssertEqual(DexcomG6PreemptiveRestart.requestedStartDate(now: now, extended: true).timeIntervalSince1970, 1_799_733_600)
    }

    func testFirmwareGate() {
        for version in ["1.6.5.23", "1.6.5.25", "1.6.5.27", "2.18.2.67"] {
            XCTAssertTrue(DexcomG6PreemptiveRestart.isCapable(firmware: version), version)
        }
        // other revisions, G6 Plus, ONE and an unknown firmware never get a restart
        for version in ["2.18.2.88", "2.24.2.88", "2.27.2.98", "2.4.2.88", "30.192.103.34", "1.6.5.99", ""] {
            XCTAssertFalse(DexcomG6PreemptiveRestart.isCapable(firmware: version), version)
        }
        XCTAssertFalse(DexcomG6PreemptiveRestart.isCapable(firmware: nil))
        XCTAssertTrue(DexcomG6PreemptiveRestart.supportsExtendedTimeTravel(firmware: "1.6.5.25"))
        XCTAssertFalse(DexcomG6PreemptiveRestart.supportsExtendedTimeTravel(firmware: "1.6.5.23"))
        XCTAssertFalse(DexcomG6PreemptiveRestart.supportsExtendedTimeTravel(firmware: "2.18.2.67"))
        XCTAssertFalse(DexcomG6PreemptiveRestart.supportsExtendedTimeTravel(firmware: nil))
    }

    func testRequestsAreSpacedBySixHours() {
        XCTAssertTrue(DexcomG6PreemptiveRestart.mayRequest(lastRequest: nil, now: now))
        XCTAssertFalse(DexcomG6PreemptiveRestart.mayRequest(lastRequest: now.addingTimeInterval(-5 * 3_600), now: now))
        XCTAssertTrue(DexcomG6PreemptiveRestart.mayRequest(lastRequest: now.addingTimeInterval(-6 * 3_600), now: now))
    }

    // MARK: session age

    func testSessionDurationAndDueBoundaries() throws {
        // transmitter time 3_456_000 s (40 days); the session start counter is that minus the age
        let cases: [(age: UInt32, isDue: Bool)] = [
            (777_599, false),
            (777_600, false),
            (777_601, true),
            (2_591_999, true),
            (2_592_000, false)
        ]
        for testCase in cases {
            let clock = try sessionClock(transmitterTime: 3_456_000, startCounter: 3_456_000 - testCase.age)
            XCTAssertEqual(clock.sessionDuration, TimeInterval(testCase.age))
            XCTAssertEqual(DexcomG6PreemptiveRestart.isDue(sessionDuration: clock.sessionDuration), testCase.isDue, "age \(testCase.age)")
        }
    }

    func testNoSessionIsNeverDue() throws {
        // the counter equals the transmitter time: no session in progress
        XCTAssertNil(try sessionClock(transmitterTime: 3_456_000, startCounter: 3_456_000).sessionDuration)
        // a zero counter is the sentinel of a transmitter without a session
        XCTAssertNil(try sessionClock(transmitterTime: 3_456_000, startCounter: 0).sessionDuration)
        XCTAssertFalse(DexcomG6PreemptiveRestart.isDue(sessionDuration: nil))
    }

    // MARK: commands

    func testStartCommandBytes() {
        let message = DexcomSessionStartTxMessage(startDate: Date(timeIntervalSince1970: 1_799_993_400), transmitterTime: 3_449_401)
        XCTAssertEqual([UInt8](message.data), [0x26, 0x39, 0xa2, 0x34, 0x00, 0x38, 0xb8, 0x49, 0x6b, 0x8d, 0xfa] as [UInt8])
    }

    func testStopCommandBytes() {
        let message = DexcomSessionStopTxMessage(stopDate: Date(timeIntervalSince1970: 1_799_993_400), transmitterStartDate: transmitterStartDate)
        XCTAssertEqual([UInt8](message.data), [0x28, 0x38, 0xa2, 0x34, 0x00, 0x1e, 0xb9] as [UInt8])
    }

    func testStartCommandHasTheLayoutOfAStartWithoutSensorCode() throws {
        let startDate = Date(timeIntervalSince1970: 1_799_993_400)
        let noCode = try XCTUnwrap(DexcomCalibrationParameters(sensorCode: nil))
        // the transmitter time of the usual start is the start time less the transmitter start; here the same number is given directly
        let usual = DexcomSessionStartTxMessage(startDate: startDate, transmitterStartDate: transmitterStartDate, dexcomCalibrationParameters: noCode)
        let direct = DexcomSessionStartTxMessage(startDate: startDate, transmitterTime: 3_449_400)
        XCTAssertEqual(direct.data, usual.data)
        XCTAssertEqual(direct.data.count, 11)
    }

    // MARK: request record

    func testStartTransmitterTimeIsOneSecondAfterTheRequestedStart() {
        let record = makeRecord()
        XCTAssertEqual(record.requestedStartDate.timeIntervalSince1970, 1_799_993_400)
        XCTAssertEqual(record.startTransmitterTime(transmitterStartDate: transmitterStartDate), 3_449_401)
    }

    func testCommandsGoOneAtATimeStopFirst() {
        var record = makeRecord()
        XCTAssertEqual(record.nextAction(), .sendStop)
        record.stopWasSent()
        XCTAssertEqual(record.nextAction(), .wait)
        // whatever the stop answered, the start follows
        record.stopWasAnswered()
        XCTAssertEqual(record.nextAction(), .sendStart)
        record.startWasSent(startTransmitterTime: 3_449_401)
        XCTAssertEqual(record.nextAction(), .wait)
        XCTAssertEqual(record.expectedStartCounter, 3_449_401)
        record.startWasAnswered(accepted: true, now: now)
        // the normal flow goes on and reads the transmitter time that confirms the new session
        XCTAssertEqual(record.nextAction(), .proceed)
    }

    func testAnswersOutOfOrderAreIgnored() {
        var record = makeRecord()
        record.stopWasAnswered()
        XCTAssertEqual(record.stage, .stopToSend)
        record.startWasAnswered(accepted: true, now: now)
        XCTAssertEqual(record.stage, .stopToSend)
    }

    func testRefusedStartIsAskedAgainOnceAtThePresentTime() {
        var record = makeRecord()
        record.stopWasSent()
        record.stopWasAnswered()
        record.startWasSent(startTransmitterTime: 3_449_401)
        let later = now.addingTimeInterval(120)
        record.startWasAnswered(accepted: false, now: later)
        XCTAssertEqual(record.nextAction(), .sendStart)
        XCTAssertEqual(record.requestedStartDate, later)
        XCTAssertTrue(record.startsWithoutRewind)
        record.startWasSent(startTransmitterTime: 3_456_121)
        record.startWasAnswered(accepted: false, now: later.addingTimeInterval(60))
        XCTAssertEqual(record.nextAction(), .giveUp)
    }

    func testALostLinkSendsAgainWhatWasNotAnswered() {
        var record = makeRecord()
        record.stopWasSent()
        record.linkWasLost()
        XCTAssertEqual(record.nextAction(), .sendStop)
        record.stopWasSent()
        record.stopWasAnswered()
        record.startWasSent(startTransmitterTime: 3_449_401)
        record.linkWasLost()
        XCTAssertEqual(record.nextAction(), .sendStart)
        // an accepted start is not sent again
        record.startWasSent(startTransmitterTime: 3_449_401)
        record.startWasAnswered(accepted: true, now: now)
        record.linkWasLost()
        XCTAssertEqual(record.nextAction(), .proceed)
    }

    func testStartAttemptsAreBounded() {
        var record = makeRecord()
        record.stopWasSent()
        record.stopWasAnswered()
        for _ in 0..<DexcomG6PreemptiveRestart.maximumStartAttempts {
            XCTAssertEqual(record.nextAction(), .sendStart)
            record.startWasSent(startTransmitterTime: 3_449_401)
            record.linkWasLost()
        }
        XCTAssertEqual(record.nextAction(), .giveUp)
    }

    func testRequestExpiresAfterThreeHours() {
        let record = makeRecord()
        XCTAssertFalse(record.isExpired(now: now.addingTimeInterval(3 * 3_600)))
        XCTAssertTrue(record.isExpired(now: now.addingTimeInterval(3 * 3_600 + 1)))
    }

    // MARK: confirmation

    func testNewSessionCounterIsBoundToTheRunningSensor() throws {
        let record = sentRecord()
        // the transmitter reports the session start that was sent; its clock is now 6 599 s further
        let clock = try sessionClock(transmitterTime: 3_456_000, startCounter: 3_449_401)
        let identity = try XCTUnwrap(record.rebinding(clock: clock, transmitterID: transmitterID, activeSensorStartDate: sensorStartDate, now: now, tolerance: 15))
        XCTAssertEqual(identity.transmitterID, transmitterID)
        XCTAssertEqual(identity.startCounter, 3_449_401)
        XCTAssertEqual(identity.lastTransmitterTime, 3_456_000)
        XCTAssertEqual(identity.activeSensorStartDate, sensorStartDate)
        // with that identity the date of the next time message is the sensor's own, not the restarted session's
        let later = try sessionClock(transmitterTime: 3_456_300, startCounter: 3_449_401)
        XCTAssertEqual(identity.resolvedStartDate(transmitterID: transmitterID, clock: later, activeStartDate: sensorStartDate), sensorStartDate)
    }

    func testCounterWithinToleranceIsAccepted() throws {
        let record = sentRecord()
        for counter: UInt32 in [3_449_281, 3_449_521] {
            let clock = try sessionClock(transmitterTime: 3_456_000, startCounter: counter)
            XCTAssertNotNil(record.rebinding(clock: clock, transmitterID: transmitterID, activeSensorStartDate: sensorStartDate, now: now, tolerance: 15), "counter \(counter)")
        }
    }

    func testOtherSessionIsNotBound() throws {
        let record = sentRecord()
        func rebind(counter: UInt32, transmitter: String? = nil, active: Date? = nil, at moment: Date? = nil) throws -> DexcomSensorSessionIdentity? {
            let clock = try sessionClock(transmitterTime: 3_456_000, startCounter: counter)
            return record.rebinding(clock: clock, transmitterID: transmitter ?? transmitterID, activeSensorStartDate: active ?? sensorStartDate, now: moment ?? now, tolerance: 15)
        }
        // a start that is 121 s away from the one that was sent
        XCTAssertNil(try rebind(counter: 3_449_280))
        XCTAssertNil(try rebind(counter: 3_449_522))
        // the old session, another transmitter, another sensor, a request that is too old
        XCTAssertNil(try rebind(counter: 2_678_399))
        XCTAssertNil(try rebind(counter: 3_449_401, transmitter: "8ZZZZZ"))
        XCTAssertNil(try rebind(counter: 3_449_401, active: sensorStartDate.addingTimeInterval(16)))
        XCTAssertNil(try rebind(counter: 3_449_401, at: now.addingTimeInterval(3 * 3_600 + 1)))
        // nothing is bound before the start was sent
        XCTAssertNil(makeRecord().rebinding(clock: try sessionClock(transmitterTime: 3_456_000, startCounter: 3_449_401), transmitterID: transmitterID, activeSensorStartDate: sensorStartDate, now: now, tolerance: 15))
    }

    // MARK: stored state

    func testSettingIsOffByDefaultAndPerTransmitter() {
        XCTAssertFalse(DexcomG6PreemptiveRestartStore.isEnabled(for: transmitterID, userDefaults: userDefaults))
        XCTAssertFalse(DexcomG6PreemptiveRestartStore.usesExtendedTimeTravel(for: transmitterID, userDefaults: userDefaults))
        XCTAssertNil(DexcomG6PreemptiveRestartStore.lastRequest(for: transmitterID, userDefaults: userDefaults))
        DexcomG6PreemptiveRestartStore.setEnabled(true, for: transmitterID, userDefaults: userDefaults)
        XCTAssertTrue(DexcomG6PreemptiveRestartStore.isEnabled(for: transmitterID, userDefaults: userDefaults))
        XCTAssertFalse(DexcomG6PreemptiveRestartStore.isEnabled(for: "8ZZZZZ", userDefaults: userDefaults))
    }

    func testRecordSurvivesStorageAndClearForgetsTheTransmitter() throws {
        var record = makeRecord()
        record.stopWasSent()
        record.stopWasAnswered()
        record.startWasSent(startTransmitterTime: 3_449_401)
        DexcomG6PreemptiveRestartStore.save(record, userDefaults: userDefaults)
        XCTAssertEqual(DexcomG6PreemptiveRestartStore.record(userDefaults: userDefaults), record)

        DexcomG6PreemptiveRestartStore.setEnabled(true, for: transmitterID, userDefaults: userDefaults)
        DexcomG6PreemptiveRestartStore.setUsesExtendedTimeTravel(true, for: transmitterID, userDefaults: userDefaults)
        DexcomG6PreemptiveRestartStore.setLastRequest(now, for: transmitterID, userDefaults: userDefaults)
        DexcomG6PreemptiveRestartStore.clear(for: transmitterID, userDefaults: userDefaults)
        XCTAssertFalse(DexcomG6PreemptiveRestartStore.isEnabled(for: transmitterID, userDefaults: userDefaults))
        XCTAssertFalse(DexcomG6PreemptiveRestartStore.usesExtendedTimeTravel(for: transmitterID, userDefaults: userDefaults))
        XCTAssertNil(DexcomG6PreemptiveRestartStore.lastRequest(for: transmitterID, userDefaults: userDefaults))
        XCTAssertNil(DexcomG6PreemptiveRestartStore.record(userDefaults: userDefaults))
    }

    func testStateIsExcludedFromPortableBackups() {
        XCTAssertFalse(BackupService.isPortableSetting(DexcomG6PreemptiveRestartStore.keyPrefix + "enabled." + transmitterID))
        XCTAssertFalse(BackupService.isPortableSetting(DexcomG6PreemptiveRestartStore.keyPrefix + "record"))
    }

    // MARK: helpers

    private func makeRecord() -> DexcomG6PreemptiveRestartRecord {
        DexcomG6PreemptiveRestartRecord(
            transmitterID: transmitterID,
            activeSensorStartDate: sensorStartDate,
            requestedStartDate: DexcomG6PreemptiveRestart.requestedStartDate(now: now, extended: false),
            now: now
        )
    }

    /// a request whose start command was sent with the transmitter time of the Python reference
    private func sentRecord() -> DexcomG6PreemptiveRestartRecord {
        var record = makeRecord()
        record.stopWasSent()
        record.stopWasAnswered()
        record.startWasSent(startTransmitterTime: 3_449_401)
        return record
    }

    private func sessionClock(transmitterTime: UInt32, startCounter: UInt32) throws -> DexcomTransmitterTimeRxMessage {
        var data = Data([0x25, 0])
        for value in [transmitterTime, startCounter] {
            for index in 0..<4 { data.append(UInt8((value >> (8 * index)) & 0xff)) }
        }
        return try XCTUnwrap(DexcomTransmitterTimeRxMessage(data: data, receivedAt: now))
    }
}
