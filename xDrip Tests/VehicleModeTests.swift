//
//  VehicleModeTests.swift
//  xdripTests
//
//  Vehicle mode: the motion state machine, the snapshot updates, the repeat notice, the car audio route match
//  and the raised low limit, including its effect on the Low and Very low alarms. Expected values come from
//  tools/vehicle_mode_reference.py (a Python port of the same rules), not from reading the code.
//  Core Motion, the audio session and notifications are never touched here.
//

import XCTest
@testable import xdrip

final class VehicleModeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var coreDataManager: CoreDataManager!
    private var savedDefaults: [String: Any] = [:]
    private let defaultsKeys = [VehicleModeKey.enabled, VehicleModeKey.raiseLow, VehicleModeKey.speak,
                                VehicleModeKey.state, VehicleModeKey.detectMotion, VehicleModeKey.detectCarAudio,
                                VehicleModeKey.notify, VehicleModeKey.repeatNotice]

    override func setUp() {
        super.setUp()
        coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        savedDefaults = [:]
        for key in defaultsKeys {
            if let value = UserDefaults.standard.object(forKey: key) { savedDefaults[key] = value }
        }
    }

    override func tearDown() {
        for key in defaultsKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        coreDataManager = nil
        super.tearDown()
    }

    private func sample(_ secondsAgo: TimeInterval, _ kind: VehicleMotionKind, _ confidence: VehicleMotionConfidence) -> VehicleMotionSample {
        VehicleMotionSample(date: now.addingTimeInterval(-secondsAgo), kind: kind, confidence: confidence)
    }

    // MARK: - motion state

    func testAutomotiveWithAtLeastMediumConfidenceStartsVehicleMode() {
        // tools/vehicle_mode_reference.py: medium True, high True, low None
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .automotive, .medium)], wasActive: false, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .automotive, .high)], wasActive: false, now: now), true)
        XCTAssertNil(VehicleModeRules.nextMotionState(samples: [sample(60, .automotive, .low)], wasActive: false, now: now))
    }

    func testAPersonMovingEndsVehicleModeAtOnce() {
        // walking high, running medium, cycling high: False; walking low: None
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .walking, .high)], wasActive: true, now: now), false)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .running, .medium)], wasActive: true, now: now), false)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .cycling, .high)], wasActive: true, now: now), false)
        XCTAssertNil(VehicleModeRules.nextMotionState(samples: [sample(60, .walking, .low)], wasActive: true, now: now))
    }

    func testAStopEndsVehicleModeOnlyAfterTheHold() {
        // stationary 120 s ago True, 299 s True, 300 s False, 600 s False; 600 s with the mode off: False
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(120, .stationary, .high)], wasActive: true, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(299, .stationary, .high)], wasActive: true, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(300, .stationary, .high)], wasActive: true, now: now), false)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(600, .stationary, .medium)], wasActive: true, now: now), false)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(600, .stationary, .medium)], wasActive: false, now: now), false)
    }

    func testUnknownAndEmptyHistoryChangeNothing() {
        XCTAssertNil(VehicleModeRules.nextMotionState(samples: [sample(60, .unknown, .high)], wasActive: true, now: now))
        XCTAssertNil(VehicleModeRules.nextMotionState(samples: [], wasActive: true, now: now))
    }

    func testTheNewestUsableSampleDecides() {
        // automotive then walking (off): False; walking then automotive: True; automotive then 3 minute stop (on): True;
        // automotive then low confidence walking (on): True; walking and automotive at one instant (on): True
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(900, .automotive, .high), sample(300, .walking, .high)], wasActive: false, now: now), false)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(900, .walking, .high), sample(300, .automotive, .medium)], wasActive: false, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(1800, .automotive, .high), sample(180, .stationary, .high)], wasActive: true, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(1800, .automotive, .high), sample(180, .walking, .low)], wasActive: true, now: now), true)
        XCTAssertEqual(VehicleModeRules.nextMotionState(samples: [sample(60, .walking, .high), sample(60, .automotive, .high)], wasActive: true, now: now), true)
    }

    func testRecheckDelayCountsDownTheHold() {
        // stationary 2 min ago 181.0, 299 s ago 2.0, 400 s ago 1.0; low confidence, automotive, a stop followed by driving, empty: None
        XCTAssertEqual(VehicleModeRules.stationaryRecheckDelay(samples: [sample(120, .stationary, .high)], now: now), 181.0)
        XCTAssertEqual(VehicleModeRules.stationaryRecheckDelay(samples: [sample(299, .stationary, .high)], now: now), 2.0)
        XCTAssertEqual(VehicleModeRules.stationaryRecheckDelay(samples: [sample(400, .stationary, .medium)], now: now), 1.0)
        XCTAssertNil(VehicleModeRules.stationaryRecheckDelay(samples: [sample(120, .stationary, .low)], now: now))
        XCTAssertNil(VehicleModeRules.stationaryRecheckDelay(samples: [sample(120, .automotive, .high)], now: now))
        XCTAssertNil(VehicleModeRules.stationaryRecheckDelay(samples: [sample(600, .stationary, .high), sample(60, .automotive, .high)], now: now))
        XCTAssertNil(VehicleModeRules.stationaryRecheckDelay(samples: [], now: now))
    }

    // MARK: - snapshot

    private func snapshot(motion: Bool = false, confirmed: TimeInterval? = nil, audio: Bool = false,
                          since: TimeInterval? = nil, notice: TimeInterval? = nil) -> VehicleModeSnapshot {
        // the offsets are seconds before `now`
        func date(_ secondsAgo: TimeInterval?) -> Date? { secondsAgo.map { now.addingTimeInterval(-$0) } }
        return VehicleModeSnapshot(motionActive: motion, motionConfirmedAt: date(confirmed), audioActive: audio,
                                   activeSince: date(since), lastNoticeAt: date(notice))
    }

    func testAMotionStartRecordsWhenVehicleModeBegan() {
        let off = snapshot()
        XCTAssertEqual(VehicleModeRules.updated(off, motion: true, audio: nil, now: now), snapshot(motion: true, confirmed: 0, since: 0))
        XCTAssertEqual(VehicleModeRules.updated(off, motion: nil, audio: true, now: now), snapshot(audio: true, since: 0))
        XCTAssertEqual(VehicleModeRules.updated(off, motion: nil, audio: nil, now: now), off)
    }

    func testConfirmingAgainKeepsTheStartAndTheNotice() {
        let on = snapshot(motion: true, confirmed: 3600, since: 3600, notice: 3000)
        // confirmed again: activeSince 1799996400, lastNoticeAt 1799997000, motionConfirmedAt now
        XCTAssertEqual(VehicleModeRules.updated(on, motion: true, audio: nil, now: now), snapshot(motion: true, confirmed: 0, since: 3600, notice: 3000))
        // no word from the source, still fresh: unchanged
        XCTAssertEqual(VehicleModeRules.updated(on, motion: nil, audio: nil, now: now), on)
        // both sources on
        XCTAssertEqual(VehicleModeRules.updated(on, motion: true, audio: true, now: now), snapshot(motion: true, confirmed: 0, audio: true, since: 3600, notice: 3000))
    }

    func testEndingTheLastSourceClearsEverything() {
        let on = snapshot(motion: true, confirmed: 3600, since: 3600, notice: 3000)
        XCTAssertEqual(VehicleModeRules.updated(on, motion: false, audio: nil, now: now), snapshot())
        let audioOn = snapshot(audio: true, since: 600, notice: 600)
        XCTAssertEqual(VehicleModeRules.updated(audioOn, motion: nil, audio: false, now: now), snapshot())
        // the other source still holds the mode
        XCTAssertEqual(VehicleModeRules.updated(audioOn, motion: false, audio: nil, now: now), audioOn)
    }

    func testTheMotionStateEndsTwelveHoursAfterTheLastWord() {
        // 12 h: ended; 11 h 59 min: kept; no confirmation time: stamped with now; audio keeps the mode
        let stale = snapshot(motion: true, confirmed: 12 * 3600, since: 13 * 3600, notice: 3000)
        XCTAssertEqual(VehicleModeRules.updated(stale, motion: nil, audio: nil, now: now), snapshot())
        let almost = snapshot(motion: true, confirmed: 12 * 3600 - 60, since: 3600, notice: 3000)
        XCTAssertEqual(VehicleModeRules.updated(almost, motion: nil, audio: nil, now: now), almost)
        let unstamped = snapshot(motion: true, confirmed: nil, since: 3600, notice: 3000)
        XCTAssertEqual(VehicleModeRules.updated(unstamped, motion: nil, audio: nil, now: now), snapshot(motion: true, confirmed: 0, since: 3600, notice: 3000))
        let withAudio = snapshot(motion: true, confirmed: 12 * 3600, audio: true, since: 3600, notice: 3000)
        XCTAssertEqual(VehicleModeRules.updated(withAudio, motion: nil, audio: nil, now: now), snapshot(audio: true, since: 3600, notice: 3000))
    }

    func testSnapshotSurvivesStorage() throws {
        let original = snapshot(motion: true, confirmed: 30, audio: true, since: 90, notice: 60)
        let decoded = try JSONDecoder().decode(VehicleModeSnapshot.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        UserDefaults.standard.removeObject(forKey: VehicleModeKey.state)
        XCTAssertEqual(VehicleMode.snapshot(), VehicleModeSnapshot())
        VehicleMode.save(original)
        XCTAssertEqual(VehicleMode.snapshot(), original)
    }

    // MARK: - notice, audio route

    func testTheNoticeRepeatsAfterMoreThanNinetyMinutes() {
        // 30, 89, 90 min: False; 91, 200 min: True; no earlier notice: False
        for (minutes, expected) in [(30.0, false), (89, false), (90, false), (91, true), (200, true)] {
            XCTAssertEqual(VehicleModeRules.shouldRepeatNotice(lastNoticeAt: now.addingTimeInterval(-minutes * 60), now: now), expected, "\(minutes) min")
        }
        XCTAssertFalse(VehicleModeRules.shouldRepeatNotice(lastNoticeAt: nil, now: now))
    }

    func testCarAudioRoute() {
        let carPlay = VehicleAudioPort(isCarAudio: true, isBluetooth: false, name: "CarPlay")
        let car = VehicleAudioPort(isCarAudio: false, isBluetooth: true, name: "My Car")
        let airPods = VehicleAudioPort(isCarAudio: false, isBluetooth: true, name: "AirPods")
        let speaker = VehicleAudioPort(isCarAudio: false, isBluetooth: false, name: "Speaker")
        let namedLikeTheCar = VehicleAudioPort(isCarAudio: false, isBluetooth: false, name: "My Car")
        // CarPlay True; learned name True (case and spaces ignored); other device False; built-in output with the same name False;
        // nothing learned False; second output matches True
        XCTAssertTrue(VehicleModeRules.isCarRoute(ports: [carPlay], learnedName: ""))
        XCTAssertTrue(VehicleModeRules.isCarRoute(ports: [car], learnedName: "my car"))
        XCTAssertTrue(VehicleModeRules.isCarRoute(ports: [car], learnedName: "  MY CAR "))
        XCTAssertFalse(VehicleModeRules.isCarRoute(ports: [airPods], learnedName: "My Car"))
        XCTAssertFalse(VehicleModeRules.isCarRoute(ports: [namedLikeTheCar], learnedName: "My Car"))
        XCTAssertFalse(VehicleModeRules.isCarRoute(ports: [car], learnedName: ""))
        XCTAssertTrue(VehicleModeRules.isCarRoute(ports: [speaker, car], learnedName: "My Car"))
        XCTAssertFalse(VehicleModeRules.isCarRoute(ports: [], learnedName: "My Car"))
    }

    // MARK: - raised low limit

    func testOnlyTheLowSideAlarmsRiseByEighteen() {
        // 70 with the mode on and the option on: very low, low, predicted low 88.0; the rest 70.0; 55 becomes 73.0
        let raised: [AlertKind] = [.verylow, .low, .predictedLow]
        for kind in raised {
            XCTAssertEqual(VehicleModeRules.effectiveLowThreshold(kind: kind, valueMgDl: 70, vehicleModeActive: true, raiseLow: true), 88.0, "\(kind)")
            XCTAssertEqual(VehicleModeRules.effectiveLowThreshold(kind: kind, valueMgDl: 70, vehicleModeActive: true, raiseLow: false), 70.0, "\(kind)")
            XCTAssertEqual(VehicleModeRules.effectiveLowThreshold(kind: kind, valueMgDl: 70, vehicleModeActive: false, raiseLow: true), 70.0, "\(kind)")
        }
        for kind in AlertKind.allCases where !raised.contains(kind) {
            XCTAssertEqual(VehicleModeRules.effectiveLowThreshold(kind: kind, valueMgDl: 70, vehicleModeActive: true, raiseLow: true), 70.0, "\(kind)")
        }
        XCTAssertEqual(VehicleModeRules.effectiveLowThreshold(kind: .low, valueMgDl: 55, vehicleModeActive: true, raiseLow: true), 73.0)
    }

    private func setVehicleMode(enabled: Bool, driving: Bool, raiseLow: Bool, speak: Bool = false) {
        UserDefaults.standard.set(enabled, forKey: VehicleModeKey.enabled)
        UserDefaults.standard.set(raiseLow, forKey: VehicleModeKey.raiseLow)
        UserDefaults.standard.set(speak, forKey: VehicleModeKey.speak)
        VehicleMode.save(snapshot(motion: driving, confirmed: driving ? 0 : nil, since: driving ? 0 : nil))
    }

    private func alertNeeded(_ kind: AlertKind, limit: Int, reading: Double) -> Bool {
        let context = coreDataManager.mainManagedObjectContext
        let alertType = AlertType(enabled: true, name: "Vehicle mode test", overrideMute: false, snooze: false,
                                  snoozePeriod: 0, vibrate: false, soundName: nil, alertEntries: nil,
                                  nsManagedObjectContext: context)
        let entry = AlertEntry(isDisabled: false, value: limit, triggerValue: 0, alertKind: kind, start: 0,
                               alertType: alertType, nsManagedObjectContext: context)
        let bgReading = BgReading(timeStamp: now, sensor: nil, calibration: nil, rawData: reading, deviceName: nil, nsManagedObjectContext: context)
        bgReading.calculatedValue = reading
        return kind.alertNeeded(currentAlertEntry: entry, nextAlertEntry: nil, lastBgReading: bgReading, nil,
                                lastCalibration: nil, transmitterBatteryInfo: nil).alertNeeded
    }

    func testTheLowAlarmUsesTheRaisedLimitWhileDriving() {
        // limit 70, reading 80 (the raised limit is 88): alarm only while driving with the option on; reading 90: never
        setVehicleMode(enabled: true, driving: false, raiseLow: true)
        XCTAssertFalse(alertNeeded(.low, limit: 70, reading: 80))
        setVehicleMode(enabled: true, driving: true, raiseLow: true)
        XCTAssertTrue(alertNeeded(.low, limit: 70, reading: 80))
        XCTAssertFalse(alertNeeded(.low, limit: 70, reading: 90))
        setVehicleMode(enabled: true, driving: true, raiseLow: false)
        XCTAssertFalse(alertNeeded(.low, limit: 70, reading: 80))
        setVehicleMode(enabled: false, driving: true, raiseLow: true)
        XCTAssertFalse(alertNeeded(.low, limit: 70, reading: 80))
    }

    func testTheVeryLowAlarmRisesAndTheHighAlarmDoesNot() {
        // very low limit 55 becomes 73: reading 60 alarms while driving only
        setVehicleMode(enabled: true, driving: false, raiseLow: true)
        XCTAssertFalse(alertNeeded(.verylow, limit: 55, reading: 60))
        setVehicleMode(enabled: true, driving: true, raiseLow: true)
        XCTAssertTrue(alertNeeded(.verylow, limit: 55, reading: 60))
        // high limit 180, reading 170: no alarm in either state
        XCTAssertFalse(alertNeeded(.high, limit: 180, reading: 170))
        XCTAssertTrue(alertNeeded(.high, limit: 180, reading: 190))
    }

    // MARK: - facade

    func testSpeechFollowsVehicleModeOnlyWhileDriving() {
        setVehicleMode(enabled: true, driving: true, raiseLow: false, speak: true)
        XCTAssertTrue(VehicleMode.isActive)
        XCTAssertTrue(VehicleMode.speaksReadings)
        setVehicleMode(enabled: true, driving: false, raiseLow: false, speak: true)
        XCTAssertFalse(VehicleMode.speaksReadings)
        setVehicleMode(enabled: true, driving: true, raiseLow: false, speak: false)
        XCTAssertFalse(VehicleMode.speaksReadings)
        setVehicleMode(enabled: false, driving: true, raiseLow: false, speak: true)
        XCTAssertFalse(VehicleMode.isActive)
        XCTAssertFalse(VehicleMode.speaksReadings)
    }

    func testDefaultsAreOffExceptMotionDetectionAndTheNotice() {
        for key in defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertFalse(VehicleMode.isEnabled)
        XCTAssertTrue(VehicleMode.detectsMotion)
        XCTAssertFalse(VehicleMode.detectsCarAudio)
        XCTAssertFalse(VehicleMode.raisesLowLimits)
        XCTAssertFalse(VehicleMode.speaksReadingsSetting)
        XCTAssertTrue(VehicleMode.notifiesOnStart)
        XCTAssertTrue(VehicleMode.repeatsNotice)
        XCTAssertFalse(VehicleMode.isActive)
    }
}

/// The texts of the settings screen.
final class VehicleModeFormatTests: XCTestCase {
    func testTheRaisedLimitsAreWrittenOut() {
        XCTAssertTrue(VehicleModeFormat.raisedLimits(limits: [54, 70], isMgDl: false).contains("3.0"))
        XCTAssertTrue(VehicleModeFormat.raisedLimits(limits: [54, 70], isMgDl: false).contains("4.0"))
        XCTAssertTrue(VehicleModeFormat.raisedLimits(limits: [54, 70], isMgDl: true).contains("72"))
        XCTAssertTrue(VehicleModeFormat.raisedLimits(limits: [54, 70], isMgDl: true).contains("88"))
    }

    func testWithoutLimitsOnlyTheStepIsNamed() {
        let text = VehicleModeFormat.raisedLimits(limits: [], isMgDl: true)
        XCTAssertTrue(text.contains("18"))
        XCTAssertFalse(text.contains(":"))
    }

    func testTheStartIsNamedOnlyWhileDriving() {
        var snapshot = VehicleModeSnapshot()
        XCTAssertNil(VehicleModeFormat.since(snapshot, time: { _ in "20:58" }))
        snapshot.motionActive = true
        XCTAssertNil(VehicleModeFormat.since(snapshot, time: { _ in "20:58" }))
        snapshot.activeSince = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(VehicleModeFormat.since(snapshot, time: { _ in "20:58" })?.contains("20:58"), true)
    }
}

/// Reading the value once when the phone connects to the car.
final class VehicleModeCarAnnouncementTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func announces(was: Bool, is connected: Bool, minutesSinceLast: Double?) -> Bool {
        VehicleModeRules.shouldAnnounceOnCar(
            wasConnected: was, isConnected: connected,
            lastAnnouncedAt: minutesSinceLast.map { now.addingTimeInterval(-$0 * 60) }, now: now
        )
    }

    func testOnlyAConnectionToTheCarIsAnnounced() {
        XCTAssertTrue(announces(was: false, is: true, minutesSinceLast: nil))
        XCTAssertFalse(announces(was: true, is: true, minutesSinceLast: nil))
        XCTAssertFalse(announces(was: true, is: false, minutesSinceLast: nil))
        XCTAssertFalse(announces(was: false, is: false, minutesSinceLast: nil))
    }

    func testAFlappingCarRouteIsNotAnnouncedAgainWithinTenMinutes() {
        XCTAssertFalse(announces(was: false, is: true, minutesSinceLast: 5))
        XCTAssertTrue(announces(was: false, is: true, minutesSinceLast: 10))
    }
}
