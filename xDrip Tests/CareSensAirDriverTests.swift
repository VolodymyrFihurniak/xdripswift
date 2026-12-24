//
//  CareSensAirDriverTests.swift
//  xdripTests
//
//  Registration of the CareSens Air driver (enum cases, Core Data entity, troubleshooting source, add flow),
//  the retry arithmetic of `CareSensAirPolicy`, the per-address state and the texts. The protocol, the session
//  and the calibration engine bridge have their own test files (their vectors come from the unchanged JugglucoNG
//  Kotlin run on the JVM). The expectations here are plain arithmetic on the policy constants (5 * 2^(n-1)
//  seconds, a cap of two earlier records, 310 seconds overdue), written down before running anything. Nothing
//  here talks to a real transmitter and the driver was never tried on one.
//

import XCTest
@testable import xdrip

final class CareSensAirDriverTests: XCTestCase {

    // MARK: - registration

    func testCareSensAirIsAvailableInTheDirectCGMAddFlow() {
        XCTAssertEqual(BluetoothPeripheralType.careSensAirType.category(), .CGM)
        XCTAssertEqual(BluetoothPeripheralType.careSensAirType.rawValue, "CareSensAir")
        XCTAssertTrue(BluetoothPeripheralType.preferredSelectionOrder[.CGM]?.contains(.careSensAirType) == true)
        XCTAssertEqual(BluetoothPeripheralType.careSensAirType.onlineHelpTopic, .addDirectCGM)
        XCTAssertTrue(BluetoothPeripheralType.careSensAirType.offersDiscoveryList)
    }

    func testCareSensAirTransmitterTypeProperties() {
        XCTAssertEqual(CGMTransmitterType.careSensAir.rawValue, "CareSensAir")
        XCTAssertEqual(CGMTransmitterType.careSensAir.sensorType(), .careSensAir)
        XCTAssertEqual(CGMSensorType.careSensAir.rawValue, "CareSensAir")
        XCTAssertTrue(CGMTransmitterType.careSensAir.canDetectNewSensor())
        XCTAssertFalse(CGMTransmitterType.careSensAir.allowManualSensorStart())
        XCTAssertEqual(CGMTransmitterType.careSensAir.detailedDescription(), "CareSens Air")
    }

    func testCareSensAirTroubleshootingSource() throws {
        XCTAssertEqual(TroubleshootingLogSource(directTransmitterType: .careSensAir), .careSensAir)
        let source = try XCTUnwrap(TroubleshootingLogSource(bluetoothPeripheralType: .careSensAirType))
        XCTAssertEqual(source, .careSensAir)
        XCTAssertEqual(source.name, "CareSens Air")
        XCTAssertFalse(source.isFollowerSource)
    }

    func testCareSensAirEntityRoundTripsThroughCoreData() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        let careSensAir = CareSensAir(address: "test-caresens-air", name: "CSAir 1234", alias: nil, nsManagedObjectContext: context)
        XCTAssertEqual(careSensAir.bluetoothPeripheralType(), .careSensAirType)
        XCTAssertTrue(careSensAir.blePeripheral.shouldconnect)

        coreDataManager.saveChanges()
        let objectID = careSensAir.blePeripheral.objectID
        context.reset()

        let restored = try XCTUnwrap(context.existingObject(with: objectID) as? BLEPeripheral)
        XCTAssertNotNil(restored.careSensAir)
        XCTAssertNil(restored.ottai)
        XCTAssertNil(restored.mq)
        XCTAssertNil(restored.anytime)
        XCTAssertNil(restored.aiDex)
        XCTAssertNil(restored.iCan)
        XCTAssertNil(restored.sibionics2)
        XCTAssertEqual(restored.careSensAir?.bluetoothPeripheralType(), .careSensAirType)
    }

    // MARK: - retry arithmetic

    func testFailureBackoffDoublesFromFiveSecondsAndStopsAtEightySeconds() {
        // failures 0 and 1 both mean the first failure: 5 * 2^0
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 0), 5)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 1), 5)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 2), 10)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 3), 20)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 4), 40)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 5), 80)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 6), 80)
        XCTAssertEqual(CareSensAirPolicy.failureBackoff(failures: 1000), 80)
    }

    /// A sensor that delivers is asked for again while the app is still awake after the disconnect.
    func testADeliveringSensorIsAskedForAgainWithinEightSeconds() {
        XCTAssertEqual(CareSensAirPolicy.reconnectDelay(failures: 1, hasDelivered: true), 5)
        XCTAssertEqual(CareSensAirPolicy.reconnectDelay(failures: 2, hasDelivered: true), 8)
        XCTAssertEqual(CareSensAirPolicy.reconnectDelay(failures: 1000, hasDelivered: true), 8)
    }

    func testASensorThatIsStillBeingPairedKeepsTheGrowingPause() {
        XCTAssertEqual(CareSensAirPolicy.reconnectDelay(failures: 2, hasDelivered: false), 10)
        XCTAssertEqual(CareSensAirPolicy.reconnectDelay(failures: 1000, hasDelivered: false), 80)
    }

    func testRequestCursorNeverGoesBelowZero() {
        XCTAssertEqual(CareSensAirPolicy.requestCursor(sessionCursor: 10, earlier: 0), 10)
        XCTAssertEqual(CareSensAirPolicy.requestCursor(sessionCursor: 10, earlier: 2), 8)
        XCTAssertEqual(CareSensAirPolicy.requestCursor(sessionCursor: 1, earlier: 2), 0)
        XCTAssertEqual(CareSensAirPolicy.requestCursor(sessionCursor: 0, earlier: 0), 0)
    }

    func testEarlierRequestGrowsByOneUpToTwoWhenARecordIsOverdue() {
        let last: Int64 = 1_700_000_000
        let overdue = last + CareSensAirPolicy.emptyResponseOverdueSeconds + 1

        func next(_ current: Int, cursor: Int = 10) -> Int {
            return CareSensAirPolicy.nextEarlierRequest(
                current: current, cursor: cursor, lastMeasurementSeconds: last, now: overdue,
                askedCount: true, batchCount: 0, acceptedRecord: false, newerClockOnOldSequence: false)
        }

        XCTAssertEqual(next(0), 1)
        XCTAssertEqual(next(1), 2)
        XCTAssertEqual(next(2), 2)
        // never earlier than the first record
        XCTAssertEqual(next(0, cursor: 0), 0)
        XCTAssertEqual(next(1, cursor: 1), 1)
    }

    func testEarlierRequestStaysWhenNothingIsOverdueOrTheBatchWasNotEmpty() {
        let last: Int64 = 1_700_000_000
        let atLimit = last + CareSensAirPolicy.emptyResponseOverdueSeconds

        func next(now: Int64 = last + 311, asked: Bool = true, batch: Int = 0, accepted: Bool = false,
                  newerClock: Bool = false, lastMeasurement: Int64? = last) -> Int {
            return CareSensAirPolicy.nextEarlierRequest(
                current: 1, cursor: 10, lastMeasurementSeconds: lastMeasurement, now: now,
                askedCount: asked, batchCount: batch, acceptedRecord: accepted, newerClockOnOldSequence: newerClock)
        }

        // control: all conditions met moves it
        XCTAssertEqual(next(), 2)
        // exactly 310 seconds is not yet overdue
        XCTAssertEqual(next(now: atLimit), 1)
        XCTAssertEqual(next(asked: false), 1)
        XCTAssertEqual(next(batch: 1), 1)
        XCTAssertEqual(next(accepted: true), 1)
        XCTAssertEqual(next(newerClock: true), 1)
        XCTAssertEqual(next(lastMeasurement: nil), 1)
    }

    // MARK: - per-address state

    func testDeviceStateDefaultsMeanNothingKnownYet() {
        let state = CareSensAirDeviceState()
        XCTAssertNil(state.serial)
        XCTAssertNil(state.firmware)
        XCTAssertFalse(state.registered)
        XCTAssertFalse(state.registrationRefused)
        XCTAssertEqual(state.sensorStartSeconds, 0)
        XCTAssertEqual(state.announcedStartSeconds, 0)
        XCTAssertEqual(state.deliveredSequence, 0)
        XCTAssertNil(state.lastReadingDate)
        XCTAssertNil(state.problem)
        XCTAssertNil(state.missingFrom)
        XCTAssertNil(state.missingTo)
    }

    func testDeviceStateSurvivesEncodingAndDecoding() throws {
        var state = CareSensAirDeviceState()
        state.advertisedName = "CSAir 1234"
        state.serial = "ABCDEF123456"
        state.firmware = "1.5.0"
        state.registered = true
        state.sensorStartSeconds = 1_700_000_000
        state.announcedStartSeconds = 1_700_000_000
        state.deliveredSequence = 42
        state.lastReadingDate = Date(timeIntervalSince1970: 1_700_012_600)
        state.lastReadingMgdl = 123.4
        state.batteryRaw = 87
        state.problem = .recordGap
        state.problemDate = Date(timeIntervalSince1970: 1_700_012_700)
        state.missingFrom = 10
        state.missingTo = 12

        let data = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(CareSensAirDeviceState.self, from: data)

        XCTAssertEqual(restored, state)
    }

    func testDeviceStoreKeepsStatePerAddressAndClearsIt() {
        let first = "test-caresens-air-store-1"
        let second = "test-caresens-air-store-2"
        CareSensAirDeviceStore.clear(address: first)
        CareSensAirDeviceStore.clear(address: second)
        defer {
            CareSensAirDeviceStore.clear(address: first)
            CareSensAirDeviceStore.clear(address: second)
        }

        XCTAssertEqual(CareSensAirDeviceStore.load(address: first), CareSensAirDeviceState())

        CareSensAirDeviceStore.update(address: first) { $0.deliveredSequence = 7; $0.problem = .timedOut }

        XCTAssertEqual(CareSensAirDeviceStore.load(address: first).deliveredSequence, 7)
        XCTAssertEqual(CareSensAirDeviceStore.load(address: first).problem, .timedOut)
        XCTAssertEqual(CareSensAirDeviceStore.load(address: second), CareSensAirDeviceState())

        CareSensAirDeviceStore.clear(address: first)
        XCTAssertEqual(CareSensAirDeviceStore.load(address: first), CareSensAirDeviceState())
    }

    // MARK: - texts

    func testEveryLinkProblemHasItsOwnText() {
        let problems: [CareSensAirLinkProblem] = [
            .linkLost, .notACareSensAir, .serialUnreadable, .registrationRefused, .pairingNotCompleted,
            .authenticationFailed, .transmitterEnded, .transmitterReset, .factoryTransfer, .timedOut,
            .writeFailed, .calculationFailed, .storageFailed, .recordGap, .sequenceMayHaveReset
        ]
        let texts = problems.map { Texts_BluetoothPeripheralView.caresensAirProblem($0) }

        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, problems.count)
    }

    func testMissingHistoryTextNamesBothEnds() {
        let text = String(format: Texts_BluetoothPeripheralView.caresensAirMissingHistoryFormat, Int32(10), Int32(12))
        XCTAssertTrue(text.contains("10"))
        XCTAssertTrue(text.contains("12"))
    }
}
