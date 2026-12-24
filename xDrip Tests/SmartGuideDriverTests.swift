//
//  SmartGuideDriverTests.swift
//  xdripTests
//
//  Registration of the Accu-Chek SmartGuide driver (enum cases, Core Data entity, troubleshooting source, add flow)
//  and its texts. The protocol and the session logic have their own test files (`SmartGuideProtocolTests`,
//  `SmartGuideSessionTests`, vectors from `tools/smartguide_reference.py`). Nothing here talks to a real sensor and
//  the driver was never tried on one.
//

import XCTest
@testable import xdrip

final class SmartGuideDriverTests: XCTestCase {

    // MARK: - registration

    func testSmartGuideIsAvailableInTheDirectCGMAddFlow() {
        XCTAssertEqual(BluetoothPeripheralType.smartGuideType.category(), .CGM)
        XCTAssertEqual(BluetoothPeripheralType.smartGuideType.rawValue, "SmartGuide")
        XCTAssertTrue(BluetoothPeripheralType.preferredSelectionOrder[.CGM]?.contains(.smartGuideType) == true)
        XCTAssertEqual(BluetoothPeripheralType.smartGuideType.onlineHelpTopic, .addDirectCGM)
        XCTAssertTrue(BluetoothPeripheralType.smartGuideType.offersDiscoveryList)
    }

    func testSmartGuideTransmitterTypeProperties() {
        XCTAssertEqual(CGMTransmitterType.smartGuide.rawValue, "SmartGuide")
        XCTAssertEqual(CGMTransmitterType.smartGuide.sensorType(), .smartGuide)
        XCTAssertEqual(CGMSensorType.smartGuide.rawValue, "SmartGuide")
        XCTAssertTrue(CGMTransmitterType.smartGuide.canDetectNewSensor())
        XCTAssertFalse(CGMTransmitterType.smartGuide.allowManualSensorStart())
        XCTAssertEqual(CGMTransmitterType.smartGuide.detailedDescription(), "Accu-Chek SmartGuide")
    }

    func testSmartGuideTroubleshootingSource() throws {
        XCTAssertEqual(TroubleshootingLogSource(directTransmitterType: .smartGuide), .smartGuide)
        let source = try XCTUnwrap(TroubleshootingLogSource(bluetoothPeripheralType: .smartGuideType))
        XCTAssertEqual(source, .smartGuide)
        XCTAssertEqual(source.name, "Accu-Chek SmartGuide")
        XCTAssertFalse(source.isFollowerSource)
    }

    func testSmartGuideEntityRoundTripsThroughCoreData() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        let smartGuide = SmartGuide(address: "test-smartguide", name: "SmartGuide 1234", alias: nil, nsManagedObjectContext: context)
        XCTAssertEqual(smartGuide.bluetoothPeripheralType(), .smartGuideType)
        XCTAssertTrue(smartGuide.blePeripheral.shouldconnect)

        coreDataManager.saveChanges()
        let objectID = smartGuide.blePeripheral.objectID
        context.reset()

        let restored = try XCTUnwrap(context.existingObject(with: objectID) as? BLEPeripheral)
        XCTAssertNotNil(restored.smartGuide)
        XCTAssertNil(restored.careSensAir)
        XCTAssertNil(restored.ottai)
        XCTAssertNil(restored.mq)
        XCTAssertNil(restored.anytime)
        XCTAssertNil(restored.aiDex)
        XCTAssertNil(restored.iCan)
        XCTAssertNil(restored.sibionics2)
        XCTAssertEqual(restored.smartGuide?.bluetoothPeripheralType(), .smartGuideType)
    }

    // MARK: - texts

    func testEveryLinkProblemHasItsOwnText() {
        let problems: [SmartGuideLinkProblem] = [
            .linkLost, .notASmartGuide, .pairingNotCompleted, .timedOut, .writeFailed,
            .silent, .invalidPacket, .crcMismatch, .sensorFault, .startUnknown
        ]
        let texts = problems.map { Texts_BluetoothPeripheralView.smartGuideProblem($0) }

        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, problems.count)
    }

    func testEveryCalibrationOutcomeHasItsOwnText() {
        let outcomes: [SmartGuideCalibrationOutcome] = [.queued, .sent, .accepted, .refused, .notAllowed, .expired]
        let texts = outcomes.map { Texts_BluetoothPeripheralView.smartGuideOutcome($0) }

        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, outcomes.count)
    }

    func testStatusLineIsPlainWhenNothingIsFlagged() {
        XCTAssertEqual(Texts_BluetoothPeripheralView.smartGuideStatus(SmartGuideAnnunciation()),
                       Texts_BluetoothPeripheralView.smartGuideNoStatus)
    }

    func testStatusLineListsFlagsInOctetOrder() {
        // warning 0x03 = session stopped + battery low; calibration/temperature 0x04 = calibration recommended;
        // status 0x01 = result lower than patient low
        let annunciation = SmartGuideAnnunciation(warning: 0x03, calibrationTemperature: 0x04, status: 0x01)
        let expected = [
            Texts_BluetoothPeripheralView.smartGuideFlagSessionStopped,
            Texts_BluetoothPeripheralView.smartGuideFlagBatteryLow,
            Texts_BluetoothPeripheralView.smartGuideFlagCalibrationRecommended,
            Texts_BluetoothPeripheralView.smartGuideFlagBelowPatientLow
        ].joined(separator: ", ")

        XCTAssertEqual(Texts_BluetoothPeripheralView.smartGuideStatus(annunciation), expected)
    }

    func testStatusLineNamesEveryFlagOnce() {
        let everything = SmartGuideAnnunciation(warning: 0x3F, calibrationTemperature: 0x3F, status: 0xFF)
        let line = Texts_BluetoothPeripheralView.smartGuideStatus(everything)

        // 6 warning flags + 6 calibration/temperature flags + 8 status flags
        XCTAssertEqual(line.components(separatedBy: ", ").count, 20)
        XCTAssertNotEqual(line, Texts_BluetoothPeripheralView.smartGuideNoStatus)
    }

    func testFormatStringsTakeTheirArguments() {
        XCTAssertTrue(String(format: Texts_BluetoothPeripheralView.smartGuideSessionHoursFormat, Int32(336)).contains("336"))
        XCTAssertTrue(String(format: Texts_BluetoothPeripheralView.smartGuidePeriodFormat, Int32(5)).contains("5"))
        XCTAssertTrue(String(format: Texts_BluetoothPeripheralView.smartGuideQualityFormat, 87.0).contains("87"))
        XCTAssertTrue(String(format: Texts_BluetoothPeripheralView.smartGuideFaultRecordsFormat, Int32(3)).contains("3"))

        let backfill = String(format: Texts_BluetoothPeripheralView.smartGuideBackfillFormat, Int32(100), Int32(220), "5 min")
        XCTAssertTrue(backfill.contains("100"))
        XCTAssertTrue(backfill.contains("220"))
        XCTAssertTrue(backfill.contains("5 min"))
    }
}
