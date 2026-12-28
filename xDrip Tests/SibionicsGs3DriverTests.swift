//
//  SibionicsGs3DriverTests.swift
//  xdripTests
//
//  Registration of the Sibionics GS3 China driver (enum cases, Core Data entity, troubleshooting source, add flow) and its
//  texts. The protocol and the session logic have their own test files (`SibionicsGs3ProtocolTests`,
//  `SibionicsGs3SessionTests`, values from Glucy's tests). Nothing here talks to a real sensor and the driver was never
//  tried on one.
//

import XCTest
@testable import xdrip

final class SibionicsGs3DriverTests: XCTestCase {

    // MARK: - registration

    func testGs3ChinaIsAvailableInTheDirectCGMAddFlow() {
        XCTAssertEqual(BluetoothPeripheralType.sibionicsGs3ChinaType.category(), .CGM)
        XCTAssertEqual(BluetoothPeripheralType.sibionicsGs3ChinaType.rawValue, "Sibionics GS3 China")
        XCTAssertTrue(BluetoothPeripheralType.preferredSelectionOrder[.CGM]?.contains(.sibionicsGs3ChinaType) == true)
        XCTAssertTrue(BluetoothPeripheralType.sibionicsGs3ChinaType.offersDiscoveryList)
    }

    func testGs3ChinaTransmitterTypeProperties() {
        XCTAssertEqual(CGMTransmitterType.sibionicsGs3China.rawValue, "Sibionics GS3 China")
        XCTAssertEqual(CGMTransmitterType.sibionicsGs3China.sensorType(), .sibionicsGs3China)
        XCTAssertEqual(CGMSensorType.sibionicsGs3China.rawValue, "Sibionics GS3 China")
        XCTAssertTrue(CGMTransmitterType.sibionicsGs3China.canDetectNewSensor())
        XCTAssertFalse(CGMTransmitterType.sibionicsGs3China.allowManualSensorStart())
        XCTAssertEqual(CGMTransmitterType.sibionicsGs3China.detailedDescription(), "Sibionics GS3 China")
    }

    func testGs3ChinaTroubleshootingSource() throws {
        XCTAssertEqual(TroubleshootingLogSource(directTransmitterType: .sibionicsGs3China), .sibionicsGs3China)
        let source = try XCTUnwrap(TroubleshootingLogSource(bluetoothPeripheralType: .sibionicsGs3ChinaType))
        XCTAssertEqual(source, .sibionicsGs3China)
        XCTAssertEqual(source.name, "Sibionics GS3 China")
        XCTAssertFalse(source.isFollowerSource)
    }

    func testGs3ChinaEntityRoundTripsThroughCoreData() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        let gs3 = SibionicsGs3(address: "test-gs3", name: "GS3 1234", alias: nil, nsManagedObjectContext: context)
        XCTAssertEqual(gs3.bluetoothPeripheralType(), .sibionicsGs3ChinaType)
        XCTAssertTrue(gs3.blePeripheral.shouldconnect)

        coreDataManager.saveChanges()
        let objectID = gs3.blePeripheral.objectID
        context.reset()

        let restored = try XCTUnwrap(context.existingObject(with: objectID) as? BLEPeripheral)
        XCTAssertNotNil(restored.sibionicsGs3)
        XCTAssertNil(restored.smartGuide)
        XCTAssertNil(restored.careSensAir)
        XCTAssertNil(restored.sibionics2)
        XCTAssertEqual(restored.sibionicsGs3?.bluetoothPeripheralType(), .sibionicsGs3ChinaType)
    }

    // MARK: - texts

    func testEveryLinkProblemHasItsOwnText() {
        let problems: [SibionicsGs3LinkProblem] = [
            .linkLost, .timedOut, .notAGs3, .identityUnavailable, .authRejected,
            .boundToAnotherAccount, .bindRejected, .noData, .clockRollback
        ]
        let texts = problems.map { Texts_BluetoothPeripheralView.sibionicsGs3Problem($0) }

        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, problems.count)
    }

    func testEveryTrendHasItsOwnText() {
        let trends: [SibionicsGs3Trend] = [.fallingRapidly, .falling, .stable, .rising, .risingRapidly, .notDetermined]
        let texts = trends.map { Texts_BluetoothPeripheralView.sibionicsGs3TrendName($0) }

        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, trends.count)
    }
}
