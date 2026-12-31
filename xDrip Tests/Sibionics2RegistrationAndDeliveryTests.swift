//
// Sibionics2RegistrationAndDeliveryTests.swift
//

import CoreData
import Foundation
import XCTest
@testable import xdrip

final class Sibionics2RegistrationAndDeliveryTests: XCTestCase {
    private let sensorStartDate = Date(timeIntervalSince1970: 1_700_000_000)

    private struct FixtureRow {
        let index: Int
        let rawMmol: Double
        let temperatureC: Double

        func reading(
            index overrideIndex: Int? = nil,
            rawMmol overrideRawMmol: Double? = nil,
            temperatureC overrideTemperatureC: Double? = nil,
            eventTime overrideEventTime: Date? = nil,
            sensorStartDate: Date
        ) -> Sibionics2RawReading {
            let readingIndex = overrideIndex ?? index
            return Sibionics2RawReading(
                index: readingIndex,
                eventTime: overrideEventTime ?? sensorStartDate.addingTimeInterval(TimeInterval(readingIndex * 60)),
                temperatureC: overrideTemperatureC ?? temperatureC,
                impedance: 0,
                rawMmol: overrideRawMmol ?? rawMmol,
                trend: .stable,
                reindex: 0
            )
        }
    }


    private final class CGMTransmitterDelegateSpy: CGMTransmitterDelegate {
        private(set) var receivedGlucoseData = [[GlucoseData]]()
        private(set) var receivedSensorAges = [TimeInterval?]()
        private(set) var newSensorStartDates = [Date?]()
        var glucoseExpectation: XCTestExpectation?
        var newSensorExpectation: XCTestExpectation?

        func newSensorDetected(sensorStartDate: Date?) {
            newSensorStartDates.append(sensorStartDate)
            newSensorExpectation?.fulfill()
        }

        func sensorStopDetected() {}
        func sensorNotDetected() {}

        func cgmTransmitterInfoReceived(
            glucoseData: inout [GlucoseData],
            transmitterBatteryInfo: TransmitterBatteryInfo?,
            sensorAge: TimeInterval?
        ) {
            receivedGlucoseData.append(glucoseData)
            receivedSensorAges.append(sensorAge)
            glucoseExpectation?.fulfill()
        }

        func errorOccurred(xDripError: XdripError) {}
    }

    private func fixtureRows() throws -> [FixtureRow] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "sibionics2_v116a_startup",
            withExtension: "csv"
        ))
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(whereSeparator: { $0.isNewline })
            .filter { !$0.hasPrefix("#") }
        XCTAssertEqual(String(lines.first ?? ""), "index,raw_mmol,temperature_c,exact_mmol")

        let rows = try lines.dropFirst().map { line -> FixtureRow in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            XCTAssertEqual(fields.count, 4)
            guard fields.count == 4 else {
                throw NSError(domain: "Sibionics2Fixture", code: 1)
            }
            return FixtureRow(
                index: try XCTUnwrap(Int(fields[0])),
                rawMmol: try XCTUnwrap(Double(fields[1])),
                temperatureC: try XCTUnwrap(Double(fields[2]))
            )
        }
        XCTAssertEqual(rows.map(\.index), Array(1...130))
        return rows
    }

    private func processor(
        through index: Int,
        rows: [FixtureRow]
    ) -> Sibionics2GlucoseProcessor {
        var result = Sibionics2GlucoseProcessor(sensitivity: 1.44)
        for row in rows.prefix(index) {
            _ = result.process(row.reading(sensorStartDate: sensorStartDate), mode: .replay)
        }
        return result
    }

    private func isolatedStateStore() throws -> (String, UserDefaults, Sibionics2ReadingStateStore) {
        let suiteName = "Sibionics2RegistrationAndDeliveryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (suiteName, defaults, Sibionics2ReadingStateStore(userDefaults: defaults))
    }

    private func assertIncompleteSnapshotCanReplayEarlyHistory(
        snapshot: Data?,
        address: String
    ) throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 127,
                processorSnapshot: snapshot,
                sensorStartDate: sensorStartDate
            ),
            for: address
        )

        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )

        XCTAssertNil(batchProcessor.state)
        XCTAssertNil(stateStore.load(for: address))

        _ = batchProcessor.process(
            rows.prefix(3).map { $0.reading(sensorStartDate: sensorStartDate) },
            receivedAt: sensorStartDate.addingTimeInterval(20_000)
        )

        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 3)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 3)
        XCTAssertEqual(batchProcessor.state?.sensorStartDate, sensorStartDate)
    }

    private func managedObjectModel() throws -> NSManagedObjectModel {
        let bundle = Bundle(for: BLEPeripheral.self)
        let modelURL = try XCTUnwrap(
            bundle.url(forResource: "xdrip", withExtension: "momd")
                ?? Bundle.main.url(forResource: "xdrip", withExtension: "momd")
        )
        return try XCTUnwrap(NSManagedObjectModel(contentsOf: modelURL))
    }

    private func inMemoryContext(model: NSManagedObjectModel) throws -> NSManagedObjectContext {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(
            ofType: NSInMemoryStoreType,
            configurationName: nil,
            at: nil,
            options: nil
        )
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }

    func testJugglucoReadingPreservesFactoryValueForManualCalibration() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        var readings: [BgReading] = []
        var calibrations: [Calibration] = []
        let reading = Sibionics2JugglucoCalibrator().createNewBgReading(
            rawData: 150, timeStamp: sensorStartDate.addingTimeInterval(3600), sensor: sensor,
            last3Readings: &readings, lastCalibrationsForActiveSensorInLastXDays: &calibrations,
            firstCalibration: nil, lastCalibration: nil, deviceName: nil,
            nsManagedObjectContext: context
        )
        XCTAssertEqual(reading.rawData, 150)
        XCTAssertEqual(reading.ageAdjustedRawValue, 150)
        XCTAssertEqual(reading.calculatedValue, 150)
    }

    func testXDripReadingWithoutFingerstickKeepsFactoryValue() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        var readings: [BgReading] = []
        var calibrations: [Calibration] = []
        let reading = Sibionics2XDripCalibrator().createNewBgReading(
            rawData: 150, timeStamp: sensorStartDate.addingTimeInterval(3600), sensor: sensor,
            last3Readings: &readings, lastCalibrationsForActiveSensorInLastXDays: &calibrations,
            firstCalibration: nil, lastCalibration: nil, deviceName: nil,
            nsManagedObjectContext: context
        )
        XCTAssertEqual(reading.rawData, 150)
        XCTAssertEqual(reading.ageAdjustedRawValue, 150)
        XCTAssertEqual(reading.calculatedValue, 150)
    }

    func testXDripReadingWithCalibrationButNoPriorReadingsUsesCorrectedValue() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        let calibration = Calibration(timeStamp: at, sensor: sensor, bg: 150,
            rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1, rawTimeStamp: at,
            slope: 1.2, intercept: 30, distanceFromEstimate: 0,
            estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
            deviceName: nil, nsManagedObjectContext: context)
        var readings: [BgReading] = []
        var calibrations = [calibration]
        let reading = Sibionics2XDripCalibrator().createNewBgReading(
            rawData: 125, timeStamp: at.addingTimeInterval(60), sensor: sensor,
            last3Readings: &readings, lastCalibrationsForActiveSensorInLastXDays: &calibrations,
            firstCalibration: calibration, lastCalibration: calibration, deviceName: nil,
            nsManagedObjectContext: context
        )
        XCTAssertEqual(reading.rawData, 125)
        XCTAssertEqual(reading.ageAdjustedRawValue, 125)
        XCTAssertEqual(reading.calculatedValue, 180, accuracy: 0.00001)
        XCTAssertEqual(reading.c, 180, accuracy: 0.00001)
    }

    func testXDripNonzeroCalibratedPathKeepsSharedClamp() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        let calibration = Calibration(timeStamp: at, sensor: sensor, bg: 150,
            rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1, rawTimeStamp: at,
            slope: 1.2, intercept: 30, distanceFromEstimate: 0,
            estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
            deviceName: nil, nsManagedObjectContext: context)
        let previous = BgReading(timeStamp: at, sensor: sensor, calibration: calibration,
            rawData: 100, deviceName: nil, nsManagedObjectContext: context)
        previous.calculatedValue = 150
        previous.ageAdjustedRawValue = 100
        var readings = [previous]
        var calibrations = [calibration]
        let reading = Sibionics2XDripCalibrator().createNewBgReading(
            rawData: 400, timeStamp: at.addingTimeInterval(300), sensor: sensor,
            last3Readings: &readings, lastCalibrationsForActiveSensorInLastXDays: &calibrations,
            firstCalibration: calibration, lastCalibration: calibration, deviceName: nil,
            nsManagedObjectContext: context
        )
        XCTAssertEqual(reading.calculatedValue, ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue)
    }

    func testJugglucoNewCalibrationMatchesReloadedUniqueAnchors() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-172_800), nsManagedObjectContext: context)
        func anchor(raw: Double, glucose: Double, age: TimeInterval) -> Calibration {
            let timestamp = now.addingTimeInterval(-age)
            return Calibration(
                timeStamp: timestamp, sensor: sensor, bg: glucose, rawValue: raw,
                adjustedRawValue: raw, sensorConfidence: 1, rawTimeStamp: timestamp,
                slope: 1, intercept: glucose - raw, distanceFromEstimate: 0,
                estimateRawAtTimeOfCalibration: raw, slopeConfidence: 1, deviceName: nil,
                nsManagedObjectContext: context
            )
        }
        let first = anchor(raw: 100, glucose: 110, age: 7200)
        let second = anchor(raw: 150, glucose: 155, age: 3600)
        var calibrations = [second, first]
        let reading = BgReading(
            timeStamp: now, sensor: sensor, calibration: second, rawData: 200,
            deviceName: nil, nsManagedObjectContext: context
        )
        // Existing readings from the former NoCalibrator path have a zero here.
        XCTAssertEqual(reading.ageAdjustedRawValue, 0)
        reading.calculatedValue = 200
        let calibrator = Sibionics2JugglucoCalibrator()
        let added = try XCTUnwrap(calibrator.createNewCalibration(
            bgValue: 260, lastBgReading: reading, sensor: sensor,
            lastCalibrationsForActiveSensorInLastXDays: &calibrations,
            firstCalibration: first, deviceName: nil, nsManagedObjectContext: context
        ))
        let immediateValue = reading.calculatedValue
        XCTAssertEqual(reading.ageAdjustedRawValue, 200)
        XCTAssertEqual(added.estimateRawAtTimeOfCalibration, 200)

        let request = NSFetchRequest<Calibration>(entityName: "Calibration")
        request.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: false)]
        var reloadedCalibrations = try context.fetch(request)
        XCTAssertEqual(reloadedCalibrations.count, 3)
        var priorReadings: [BgReading] = []
        let reloadedReading = calibrator.createNewBgReading(
            rawData: 200, timeStamp: added.timeStamp, sensor: sensor,
            last3Readings: &priorReadings,
            lastCalibrationsForActiveSensorInLastXDays: &reloadedCalibrations,
            firstCalibration: first, lastCalibration: added, deviceName: nil,
            nsManagedObjectContext: context
        )
        XCTAssertEqual(immediateValue, reloadedReading.calculatedValue, accuracy: 0.00001)
    }

    func testReadingRepairUsesOnlyPastAnchorsAndPreservesUnrelatedValues() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let otherSensor = Sensor(startDate: sensorStartDate.addingTimeInterval(10), nsManagedObjectContext: context)
        let base = sensorStartDate.addingTimeInterval(3600)
        func reading(_ raw: Double, at offset: TimeInterval, sensor owner: Sensor? = nil) -> BgReading {
            BgReading(timeStamp: base.addingTimeInterval(offset), sensor: owner ?? sensor,
                      calibration: nil, rawData: raw, deviceName: nil,
                      nsManagedObjectContext: context)
        }
        func anchor(_ raw: Double, _ bg: Double, at offset: TimeInterval) -> Calibration {
            let date = base.addingTimeInterval(offset)
            return Calibration(timeStamp: date, sensor: sensor, bg: bg, rawValue: raw,
                               adjustedRawValue: raw, sensorConfidence: 1, rawTimeStamp: date,
                               slope: 1, intercept: bg - raw, distanceFromEstimate: 0,
                               estimateRawAtTimeOfCalibration: raw, slopeConfidence: 1,
                               deviceName: nil, nsManagedObjectContext: context)
        }

        let before = reading(120, at: 0)
        let after = reading(120, at: 120)
        let future = anchor(120, 145, at: 60)
        let later = anchor(120, 160, at: 180)
        let manual = reading(130, at: 240)
        manual.calibrationFlag = true
        let alreadyCalculated = reading(140, at: 300)
        alreadyCalculated.calculatedValue = 170
        let invalidRaw = reading(0, at: 360)
        let other = reading(150, at: 420, sensor: otherSensor)
        try context.save()

        XCTAssertEqual(Sibionics2ReadingRepair.repair(in: context, sensor: sensor, profile: Sibionics2CalibrationProfile(mode: .jugglucoNG)), 2)
        XCTAssertEqual(before.calculatedValue, 120)
        XCTAssertEqual(after.calculatedValue, 145)
        XCTAssertEqual(manual.calculatedValue, 0)
        XCTAssertEqual(alreadyCalculated.calculatedValue, 170)
        XCTAssertEqual(invalidRaw.calculatedValue, 0)
        XCTAssertEqual(other.calculatedValue, 0)
        XCTAssertEqual(future.bg, 145)
        XCTAssertEqual(later.bg, 160)
        XCTAssertEqual(Sibionics2ReadingRepair.repair(in: context, sensor: sensor, profile: Sibionics2CalibrationProfile(mode: .jugglucoNG)), 0)
        try context.save()
        context.reset()
        let stored = try context.fetch(NSFetchRequest<BgReading>(entityName: "BgReading"))
        XCTAssertEqual(stored.filter { $0.calculatedValue > 0 }.count, 3)
    }

    func testReadingRepairUsesXDripCalibrationAtReadingTime() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        let calibration = Calibration(timeStamp: at, sensor: sensor, bg: 150,
            rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1, rawTimeStamp: at,
            slope: 1.2, intercept: 30, distanceFromEstimate: 0,
            estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1,
            deviceName: nil, nsManagedObjectContext: context)
        let before = BgReading(timeStamp: at.addingTimeInterval(-60), sensor: sensor,
            calibration: nil, rawData: 125, deviceName: nil, nsManagedObjectContext: context)
        let reading = BgReading(timeStamp: at.addingTimeInterval(60), sensor: sensor,
            calibration: nil, rawData: 125, deviceName: nil, nsManagedObjectContext: context)
        try context.save()

        XCTAssertEqual(Sibionics2ReadingRepair.repair(in: context, sensor: sensor, profile: Sibionics2CalibrationProfile(mode: .xDripPlus)), 2)
        XCTAssertEqual(before.calculatedValue, 125)
        XCTAssertEqual(reading.calculatedValue, 180, accuracy: 0.00001)
        XCTAssertEqual(reading.ageAdjustedRawValue, 125)
        XCTAssertEqual(calibration.bg, 150)
    }

    func testReadingRepairKeepsZeroConfidenceCalibrationAnchorsInBothModes() throws {
        for mode in Sibionics2CalibrationMode.allCases {
            let context = try inMemoryContext(model: managedObjectModel())
            let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
            let at = sensorStartDate.addingTimeInterval(3600)
            _ = Calibration(timeStamp: at, sensor: sensor, bg: 155,
                rawValue: 100, adjustedRawValue: 100, sensorConfidence: 0, rawTimeStamp: at,
                slope: 1.2, intercept: 30, distanceFromEstimate: 0,
                estimateRawAtTimeOfCalibration: 100, slopeConfidence: 0,
                deviceName: nil, nsManagedObjectContext: context)
            let reading = BgReading(timeStamp: at.addingTimeInterval(60), sensor: sensor,
                calibration: nil, rawData: 125, deviceName: nil, nsManagedObjectContext: context)
            try context.save()

            XCTAssertEqual(Sibionics2ReadingRepair.repair(in: context, sensor: sensor, profile: Sibionics2CalibrationProfile(mode: mode)), 1)
            XCTAssertEqual(reading.calculatedValue, 180, accuracy: 0.00001, "Mode: \(mode)")
        }
    }

    func testProbeReplayUpdatesStoredRowsWithoutAddingCadenceDuplicates() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let other = Sensor(startDate: sensorStartDate.addingTimeInterval(-3600), nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        let row = BgReading(timeStamp: at, sensor: sensor, calibration: nil, rawData: 100,
                            deviceName: nil, nsManagedObjectContext: context)
        row.calculatedValue = 100
        row.adjustedValue = 105
        row.smoothedValue = 108
        let neighbor = BgReading(timeStamp: at.addingTimeInterval(60), sensor: sensor, calibration: nil,
                                 rawData: 120, deviceName: nil, nsManagedObjectContext: context)
        neighbor.calculatedValue = 120
        let unrelated = BgReading(timeStamp: at, sensor: other, calibration: nil, rawData: 90,
                                  deviceName: nil, nsManagedObjectContext: context)
        unrelated.calculatedValue = 90
        try context.save()
        let id = row.objectID
        let stableID = row.id
        let data = [GlucoseData(timeStamp: at.addingTimeInterval(5), glucoseLevelRaw: 150)]
        XCTAssertFalse(Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                         glucoseData: data, profile: Sibionics2CalibrationProfile(mode: .xDripPlus)).isEmpty)
        XCTAssertEqual(row.rawData, 150)
        XCTAssertEqual(row.ageAdjustedRawValue, 150)
        XCTAssertEqual(row.calculatedValue, 150)
        XCTAssertEqual(row.objectID, id)
        XCTAssertEqual(row.id, stableID)
        XCTAssertEqual(row.timeStamp, at)
        XCTAssertNil(row.adjustedValue)
        XCTAssertNil(row.smoothedValue)
        XCTAssertEqual(neighbor.rawData, 120, "A neighboring minute is not the same sample")
        XCTAssertEqual(unrelated.calculatedValue, 90)
        XCTAssertTrue(Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                         glucoseData: data, profile: Sibionics2CalibrationProfile(mode: .xDripPlus)).isEmpty)
        try context.save()
        context.reset()
        let stored = try context.fetch(NSFetchRequest<BgReading>(entityName: "BgReading"))
        XCTAssertEqual(stored.count, 3)
        XCTAssertEqual(try XCTUnwrap(stored.first { $0.id == stableID }).calculatedValue, 150)
    }

    func testProbeReplayRebasesBothCalibrationModesAndPreservesFingerstick() throws {
        for mode in Sibionics2CalibrationMode.allCases {
            let context = try inMemoryContext(model: managedObjectModel())
            let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
            let at = sensorStartDate.addingTimeInterval(3600)
            let anchor = Calibration(timeStamp: at, sensor: sensor, bg: 150,
                rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1, rawTimeStamp: at,
                slope: 1, intercept: 50, distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: 100,
                slopeConfidence: 1, deviceName: nil, nsManagedObjectContext: context)
            let manual = BgReading(timeStamp: at, sensor: sensor, calibration: anchor, rawData: 100,
                                   deviceName: nil, nsManagedObjectContext: context)
            manual.calibrationFlag = true
            manual.calculatedValue = 150
            let after = BgReading(timeStamp: at.addingTimeInterval(300), sensor: sensor, calibration: anchor,
                                  rawData: 120, deviceName: nil, nsManagedObjectContext: context)
            after.calculatedValue = 170
            let anchorID = anchor.id
            let corrected = [GlucoseData(timeStamp: at, glucoseLevelRaw: 120),
                             GlucoseData(timeStamp: after.timeStamp, glucoseLevelRaw: 144)]
            XCTAssertFalse(Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                              glucoseData: corrected, profile: Sibionics2CalibrationProfile(mode: mode)).isEmpty)
            XCTAssertEqual(anchor.rawValue, 120, accuracy: 0.00001)
            XCTAssertEqual(anchor.estimateRawAtTimeOfCalibration, 120, accuracy: 0.00001)
            XCTAssertEqual(anchor.bg, 150)
            XCTAssertEqual(anchor.id, anchorID)
            XCTAssertTrue(manual.calibrationFlag)
            XCTAssertEqual(manual.calculatedValue, 150)
            XCTAssertEqual(after.calculatedValue, 174, accuracy: 0.00001)
            // Clearing/restoring the code follows the same path, with no persistent replay flag.
            let restored = [GlucoseData(timeStamp: at, glucoseLevelRaw: 100),
                            GlucoseData(timeStamp: after.timeStamp, glucoseLevelRaw: 120)]
            _ = Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                    glucoseData: restored, profile: Sibionics2CalibrationProfile(mode: mode))
            XCTAssertEqual(anchor.rawValue, 100, accuracy: 0.00001)
            XCTAssertEqual(after.calculatedValue, 170, accuracy: 0.00001)
            XCTAssertEqual(manual.calculatedValue, 150)
        }
    }

    func testProbeReplayRejectsCadenceNeighborsAndInvalidSamples() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        let row = BgReading(timeStamp: at, sensor: sensor, calibration: nil, rawData: 100,
                            deviceName: nil, nsManagedObjectContext: context)
        row.calculatedValue = 100
        for data in [[GlucoseData(timeStamp: at.addingTimeInterval(60), glucoseLevelRaw: 180)],
                     [GlucoseData(timeStamp: at.addingTimeInterval(30), glucoseLevelRaw: 180)],
                     [GlucoseData(timeStamp: at, glucoseLevelRaw: .nan)],
                     [GlucoseData(timeStamp: at, glucoseLevelRaw: 0)]] {
            XCTAssertTrue(Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                              glucoseData: data, profile: Sibionics2CalibrationProfile(mode: .jugglucoNG)).isEmpty)
        }
        XCTAssertEqual(row.calculatedValue, 100)
    }

    func testProbeReplayDoesNotApplyFutureFingerstickToOlderReading() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(3600)
        _ = Calibration(timeStamp: at.addingTimeInterval(600), sensor: sensor, bg: 180,
            rawValue: 100, adjustedRawValue: 100, sensorConfidence: 1, rawTimeStamp: at.addingTimeInterval(600),
            slope: 1, intercept: 80, distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: 100,
            slopeConfidence: 1, deviceName: nil, nsManagedObjectContext: context)
        let row = BgReading(timeStamp: at, sensor: sensor, calibration: nil, rawData: 100,
                            deviceName: nil, nsManagedObjectContext: context)
        row.calculatedValue = 100
        for mode in Sibionics2CalibrationMode.allCases {
            let value = mode == .xDripPlus ? 110.0 : 120.0
            _ = Sibionics2PersistedReadingReplay.reconcile(in: context, sensor: sensor,
                    glucoseData: [GlucoseData(timeStamp: at, glucoseLevelRaw: value)], profile: Sibionics2CalibrationProfile(mode: mode))
            XCTAssertEqual(row.calculatedValue, value)
        }
    }

    func testProbeReplayPreservesSessionButAllowsPhysicalSensorRestart() {
        XCTAssertTrue(Sibionics2PersistedReadingReplay.matchesSession(sensorStartDate,
                       sensorStartDate.addingTimeInterval(30)))
        XCTAssertFalse(Sibionics2PersistedReadingReplay.matchesSession(sensorStartDate,
                       sensorStartDate.addingTimeInterval(3600)))
    }

    func testReadingAgeOnlyMatchesSelectedSibionicsPeripheral() {
        XCTAssertTrue(SibionicsReadingAge.matchesActivePeripheral(
            viewedAddress: "AA:BB:CC:DD:EE:FF", activeAddress: "aa:bb:cc:dd:ee:ff"
        ))
        XCTAssertFalse(SibionicsReadingAge.matchesActivePeripheral(
            viewedAddress: "AA:BB:CC:DD:EE:FF", activeAddress: "11:22:33:44:55:66"
        ))
        XCTAssertFalse(SibionicsReadingAge.matchesActivePeripheral(
            viewedAddress: "AA:BB:CC:DD:EE:FF", activeAddress: nil
        ))
    }

    func testReadingAgeChangesFromSecondsToMinutesAtBoundaries() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(SibionicsReadingAge.detail(since: now.addingTimeInterval(-42), now: now),
                       String(format: Texts_BluetoothPeripheralView.sibionicsReadingAgeSecondsFormat, 42))
        XCTAssertEqual(SibionicsReadingAge.detail(since: now.addingTimeInterval(-60), now: now),
                       String(format: Texts_BluetoothPeripheralView.sibionicsReadingAgeMinutesFormat, 1))
        XCTAssertEqual(SibionicsReadingAge.detail(since: now.addingTimeInterval(-119), now: now),
                       String(format: Texts_BluetoothPeripheralView.sibionicsReadingAgeMinutesFormat, 1))
        XCTAssertEqual(SibionicsReadingAge.nextRefreshInterval(since: now.addingTimeInterval(-42.25), now: now), 0.75, accuracy: 0.001)
        XCTAssertEqual(SibionicsReadingAge.nextRefreshInterval(since: now.addingTimeInterval(-119.25), now: now), 0.75, accuracy: 0.001)
    }

    func testSibionics1SensitivityFollowsJugglucoShortCodeThenVariantFallback() {
        // Variant fallback tokens: EU YMWD016F, Hematonix YEZ1450H, Chinese GEPD802J.
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: nil, variant: .sibionics1, sibionics1Family: .eu), 1.58, accuracy: 0.0001)
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: nil, variant: .sibionics1, sibionics1Family: .hematonix), 1.47, accuracy: 0.0001)
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: nil, variant: .sibionics1, sibionics1Family: .chinese), 1.27, accuracy: 0.0001)
        XCTAssertNil(Sibionics2FactorySensitivity.sibionics1ShortCodeSensitivity(advertisedName: nil, family: .eu))
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: "ABCD1270SERIAL", variant: .sibionics1), 1.27, accuracy: 0.0001)
        XCTAssertEqual(Sibionics2FactorySensitivity.sibionics1ShortCodeSensitivity(
            advertisedName: "ABCD1270SERIAL", family: .eu) ?? 0, 1.27, accuracy: 0.0001)
        // JugglucoNG decodes the probe code only for Sibionics 2.
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: nil, probeCode: "ANY14CHARACTER", variant: .sibionics1, sibionics1Family: .eu),
            1.58, accuracy: 0.0001)
        XCTAssertEqual(Sibionics2FactorySensitivity.deriveShortCode("ABCDEF", fallback: "YMWD016F"), "00000ABC")
        XCTAssertEqual(Sibionics2FactorySensitivity.deriveShortCode("", fallback: "YMWD016F"), "YMWD016F")
        XCTAssertEqual(Sibionics1Family.resolve(protocolMode: .chinese, keyGroup: .hematonix), .chinese)
        XCTAssertEqual(Sibionics1Family.resolve(protocolMode: .v120, keyGroup: .hematonix), .hematonix)
        XCTAssertEqual(Sibionics1Family.resolve(protocolMode: nil, keyGroup: nil), .eu)
    }

    func testSibionics1LabelYieldsJugglucoShortCodeAndRejectsOtherCodes() {
        let gtin = "06972831640011"
        // Without separators the 59-character payload uses JugglucoNG's split identity window.
        let label = "01\(gtin)1125010117270101102501010121ABCDEFGH1270XYZ"
        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: label, variant: .sibionics1), .success(.shortCode("7FGH1270")))
        XCTAssertEqual(Sibionics2FactorySensitivity.sibionics1ShortCodeSensitivity(
            advertisedName: nil, family: .eu, labelShortCode: "7FGH1270") ?? 0, 1.27, accuracy: 0.0001)
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: nil, variant: .sibionics1, sibionics1Family: .eu, labelShortCode: "7FGH1270"),
            1.27, accuracy: 0.0001)

        // The GS1 Data Matrix prefix and FNC1 group separators are accepted.
        let framed = "]d201\(gtin)11250101172701011025010101\u{1D}21LT2501ABC1270"
        XCTAssertEqual(try SibionicsSensorLabel.sibionics1ShortCode(fromLabel: framed).get(), "7001ABC1")
        XCTAssertEqual(SibionicsSensorLabel.cleanPayload("]d2ab^]cd"), "AB\u{1D}CD")

        XCTAssertEqual(SibionicsSensorLabel.sibionics1ShortCode(fromLabel: "01\(gtin)1125010117270101102501010121P123456789012"),
                       .failure(.otherSensorType))
        // Wrong GTIN check digit, foreign GTIN and arbitrary text are not Sibionics labels.
        for payload in ["0106972831640012" + "1125010117270101102501010121ABCDEFGH1270XYZ",
                        "0104012345678901" + "1125010117270101102501010121ABCDEFGH1270XYZ",
                        "EU2VCZUQPSHD5Q", ""] {
            XCTAssertEqual(SibionicsSensorLabel.sibionics1ShortCode(fromLabel: payload), .failure(.notSibionicsLabel), payload)
        }
    }

    func testSibionics2LabelYieldsProbeCodeOrStructuredSerialShortCode() {
        let gtin = "06972831640011"
        let prefix = "01\(gtin)11250101172701011025010101\u{1D}21"
        // XPT form: the serial is itself a decodable 14-character probe code (1.91).
        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: prefix + "XPT4T6HJTZLK87", variant: .sibionics2),
                       .success(.probeCode("XPT4T6HJTZLK87")))
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: "P225044UHA", probeCode: "XPT4T6HJTZLK87"), 1.91, accuracy: 0.0001)

        // P form: "1" + first 15 serial characters, last 11, first 8 -> "04411520" (1.52).
        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: prefix + "P22504411520ABCD", variant: .sibionics2),
                       .success(.shortCode("04411520")))
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: "P225044UHA", labelShortCode: "04411520"), 1.52, accuracy: 0.0001)
        // The probe code still outranks a label short code.
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: "P225044UHA", probeCode: "XPT4T6HJTZLK87", labelShortCode: "04411520"),
            1.91, accuracy: 0.0001)

        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: prefix + "P22504411ZZZABCD", variant: .sibionics2),
                       .failure(.noFactoryCode))
        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: prefix + "LT2501ABC1270", variant: .sibionics2),
                       .failure(.otherSensorType))
        XCTAssertEqual(SibionicsSensorLabel.code(fromLabel: "EU2VCZUQPSHD5Q", variant: .sibionics2),
                       .failure(.notSibionicsLabel))
    }

    func testSibionics1ResetUsesItsProtocolsDirectCommandAndConfirmedKeyLeads() {
        XCTAssertEqual([UInt8](Sibionics1ChineseProtocolCodec().buildResetPacket()), [0xAA, 0x55, 0x10, 0xF1])
        XCTAssertEqual([UInt8](Sibionics2ProtocolCodec().buildGS1ResetPacket()), [0x24, 0xE7, 0x6F, 0x34])
        XCTAssertTrue(SibionicsDeviceVariant.sibionics1.supportsManualReset)
        XCTAssertFalse(SibionicsDeviceVariant.sibionics1.supportsAutoReset)
        XCTAssertTrue(SibionicsDeviceVariant.sibionics2.supportsAutoReset)
        XCTAssertEqual(Sibionics2KeyGroup.authenticationOrder(for: .sibionics1, preferred: .hematonix),
                       [.hematonix, .sijoy, .eco])
        XCTAssertEqual(Sibionics2KeyGroup.authenticationOrder(for: .sibionics2, preferred: .eco),
                       [.eco, .sijoy, .hematonix])
    }

    func testSibionics1PeripheralFactoryPersistsExplicitVariant() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let peripheral = BluetoothPeripheralType.Sibionics1Type.createNewBluetoothPeripheral(
            withAddress: "s1-device", withName: "GS1", nsManagedObjectContext: context
        )
        let sensor = try XCTUnwrap(peripheral as? Sibionics2)
        try context.save()
        context.refresh(sensor, mergeChanges: false)
        XCTAssertEqual(sensor.variant, .sibionics1)
        XCTAssertEqual(sensor.bluetoothPeripheralType(), .Sibionics1Type)
        XCTAssertEqual(BluetoothPeripheralType.Sibionics1Type.category(), .CGM)
        // JugglucoNG: manual reset for every type, automatic reset only for Sibionics 2.
        XCTAssertTrue(sensor.variant.supportsManualReset)
        XCTAssertFalse(sensor.variant.supportsAutoReset)
        XCTAssertTrue(SibionicsDeviceVariant.sibionics2.supportsAutoReset)
    }

    func testSibionics1DiscoveryRequiresServiceAndName() {
        XCTAssertTrue(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "GS1ECO", storedAddress: nil, peripheralAddress: "s1",
            variant: .sibionics1, advertisesSibionicsService: true))
        XCTAssertFalse(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "GS1ECO", storedAddress: nil, peripheralAddress: "s1",
            variant: .sibionics1, advertisesSibionicsService: false))
        XCTAssertTrue(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "GS1ECO", storedAddress: nil, peripheralAddress: "s1",
            variant: .sibionics1, advertisesSibionicsService: false,
            discoveredWithSibionicsServiceFilter: true))
        XCTAssertFalse(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "  ", storedAddress: nil, peripheralAddress: "s1",
            variant: .sibionics1, advertisesSibionicsService: true))
    }

    func testSibionics1ConfirmedProtocolPersistsAcrossSessions() throws {
        let (suite, defaults, _) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        for mode in [Sibionics1ProtocolMode.chinese, .v120] {
            var first = Sibionics1ConnectionState(savedMode: nil)
            first.confirm(mode)
            Sibionics2Configuration.setProtocolMode(first.mode, for: "sensor-uuid", userDefaults: defaults)
            let reconnect = Sibionics1ConnectionState(savedMode:
                Sibionics2Configuration.protocolMode(for: "SENSOR-UUID", userDefaults: defaults))
            XCTAssertEqual(reconnect.mode, mode)
        }
    }

    func testSibionics1ProbeFallbackAndEchoWait() {
        var session = Sibionics1ConnectionState(savedMode: nil)
        XCTAssertEqual(session.mode, .chinese)
        XCTAssertEqual(session.probeDelay, 5)
        session.receiveEcho()
        XCTAssertEqual(session.probeDelay, 30)
        XCTAssertFalse(session.confirmed)
        XCTAssertTrue(session.fallBackToV120())
        XCTAssertEqual(session.mode, .v120)
        XCTAssertFalse(session.fallBackToV120())
        var chinese = Sibionics1ConnectionState(savedMode: .chinese)
        XCTAssertFalse(chinese.confirmed)
        chinese.confirm(.chinese)
        XCTAssertFalse(chinese.fallBackToV120())
        XCTAssertTrue(chinese.requireV120(), "The V120 marker overrides a confirmed Chinese session")
        XCTAssertEqual(chinese.mode, .v120)
        XCTAssertFalse(chinese.requireV120())
        XCTAssertEqual(Sibionics1ConnectionState(savedMode: .v120).mode, .v120)
    }

    func testSibionics1ChineseReadingsUseExistingDeliveryPipeline() throws {
        let (suite, defaults, store) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var processor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: "s1", stateStore: store,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.0, stockFamily: .v115g)
        )
        let reading = Sibionics2RawReading(index: 1, eventTime: sensorStartDate.addingTimeInterval(60),
            temperatureC: 33, impedance: 0, rawMmol: 6, trend: .notDetermined, reindex: 0)
        let data = processor.process([reading], receivedAt: reading.eventTime)
        let delegate = CGMTransmitterDelegateSpy()
        Sibionics2DelegateDelivery.deliver(data, detectedNewSensor: true,
            sensorStartDate: processor.state?.sensorStartDate, sensorAge: 60, to: delegate)
        XCTAssertEqual(delegate.receivedGlucoseData.first?.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(delegate.receivedGlucoseData.first?.first?.glucoseLevelRaw), 0)
        XCTAssertEqual(processor.process([reading], receivedAt: reading.eventTime).count, 0)
    }

    func testChineseGapWaitsForExactReplayBeforeCGMDelivery() throws {
        let (suite, defaults, store) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        func makeProcessor() -> Sibionics2ReadingBatchProcessor {
            Sibionics2ReadingBatchProcessor(deviceIdentifier: "s1", stateStore: store,
                processor: Sibionics2GlucoseProcessor(sensitivity: 1, stockFamily: .v115g),
                allowsHistoricalBootstrap: true)
        }
        func reading(_ index: Int, age: Int = 0) -> Sibionics2RawReading {
            Sibionics2RawReading(index: index,
                eventTime: sensorStartDate.addingTimeInterval(Double(index * 60)),
                temperatureC: 33, impedance: 0, rawMmol: 6, trend: .notDetermined, reindex: age)
        }
        var firstConnection = makeProcessor()
        let live = reading(10)
        // Raw current samples must not reach the normal CGM/AID pipeline
        // while exact algorithm history is incomplete.
        XCTAssertTrue(firstConnection.process([live], receivedAt: live.eventTime).isEmpty)
        XCTAssertNil(firstConnection.state?.lastDeliveredIndex)
        XCTAssertTrue(firstConnection.requiresHistoryReplay)

        var reconnected = makeProcessor()
        XCTAssertTrue(reconnected.process([live], receivedAt: live.eventTime).isEmpty)
        let history = (1...10).map { reading($0, age: 10 - $0) }
        let corrected = reconnected.process(history, receivedAt: live.eventTime)
        var uninterrupted = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: "s1-reference", stateStore: store,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1, stockFamily: .v115g))
        let expected = uninterrupted.process(history, receivedAt: live.eventTime)
        XCTAssertEqual(corrected.map { $0.timeStamp }, expected.map { $0.timeStamp })
        XCTAssertEqual(corrected.map { $0.glucoseLevelRaw }, expected.map { $0.glucoseLevelRaw })
        XCTAssertFalse(corrected.isEmpty)
        XCTAssertTrue(corrected.allSatisfy { $0.glucoseLevelRaw > 0 })
        XCTAssertEqual(reconnected.state?.lastDeliveredIndex, 10)
        XCTAssertFalse(reconnected.requiresHistoryReplay)
        XCTAssertTrue(reconnected.process([live], receivedAt: live.eventTime).isEmpty)

        // A later gap also keeps uncorrected raw values out of CGM/AID.
        let later = reading(100)
        let laterData = reconnected.process([later], receivedAt: later.eventTime)
        XCTAssertTrue(laterData.isEmpty)
        XCTAssertTrue(reconnected.requiresHistoryReplay)
        XCTAssertEqual(reconnected.state?.lastDeliveredIndex, 10)
    }

    func testChineseHistoryCanBootstrapAtFirstAvailableHistoricalIndex() throws {
        let (suite, defaults, store) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "sibionics1_v115g_replay", withExtension: "csv"))
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(whereSeparator: { $0.isNewline }).dropFirst()
        let rows = try lines.map { line -> (reading: Sibionics2RawReading, expected: Double) in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            let index = try XCTUnwrap(Int(fields[0]))
            return (Sibionics2RawReading(index: index,
                eventTime: sensorStartDate.addingTimeInterval(Double(index * 60)),
                temperatureC: try XCTUnwrap(Double(fields[2])), impedance: 0,
                rawMmol: try XCTUnwrap(Double(fields[1])), trend: .notDetermined, reindex: 1),
                try XCTUnwrap(Double(fields[3])))
        }
        XCTAssertEqual(rows.first?.reading.index, 25)
        var processor = Sibionics2ReadingBatchProcessor(deviceIdentifier: "s1-fixture", stateStore: store,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.4, stockFamily: .v115g),
            allowsHistoricalBootstrap: true)
        let receivedAt = try XCTUnwrap(rows.last?.reading.eventTime).addingTimeInterval(60)
        let current = try XCTUnwrap(rows.last?.reading)
        let live = Sibionics2RawReading(index: current.index, eventTime: current.eventTime,
            temperatureC: current.temperatureC, impedance: current.impedance,
            rawMmol: current.rawMmol, trend: .notDetermined, reindex: 0)
        XCTAssertTrue(processor.process([live], receivedAt: receivedAt).isEmpty)
        XCTAssertTrue(processor.requiresHistoryReplay)
        let data = processor.process(rows.map { $0.reading }, receivedAt: receivedAt)
        let byTimestamp = Dictionary(uniqueKeysWithValues: data.map { ($0.timeStamp, $0) })
        XCTAssertEqual(data.count, rows.count)
        for row in rows where row.expected > 1 && row.reading.index % 5 == 0 {
            let result = try XCTUnwrap(byTimestamp[row.reading.eventTime])
            XCTAssertEqual(result.glucoseLevelRaw, row.expected * 18, accuracy: 0.0002)
        }
        XCTAssertFalse(processor.requiresHistoryReplay)
        XCTAssertEqual(Int(try XCTUnwrap(processor.state?.lastDeliveredIndex)), rows.last?.reading.index)
        XCTAssertTrue(processor.process(rows.map { $0.reading }, receivedAt: receivedAt).isEmpty)
    }

    func testSibionics2PeripheralFactoryAndCGMTypeMapping() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let peripheral = BluetoothPeripheralType.Sibionics2Type.createNewBluetoothPeripheral(
            withAddress: "A1-B2-C3-D4-E5-F6",
            withName: "P123ABCD",
            nsManagedObjectContext: context
        )

        let sibionics2 = try XCTUnwrap(peripheral as? Sibionics2)
        XCTAssertEqual(sibionics2.bluetoothPeripheralType(), .Sibionics2Type)
        XCTAssertEqual(sibionics2.blePeripheral.address, "A1-B2-C3-D4-E5-F6")
        XCTAssertEqual(sibionics2.blePeripheral.name, "P123ABCD")
        XCTAssertTrue(sibionics2.blePeripheral.sibionics2 === sibionics2)
        XCTAssertEqual(BluetoothPeripheralType.Sibionics2Type.category(), .CGM)
        XCTAssertEqual(CGMTransmitterType.sibionics2.sensorType(), .Sibionics2)
        XCTAssertEqual(CGMTransmitterType.sibionics2.rawValue, "Sibionics 2")
    }

    func testV32PersistentStoreLightweightMigratesAndKeepsExistingRecords() throws {
        let bundle = Bundle(for: BLEPeripheral.self)
        let momdURL = try XCTUnwrap(
            bundle.url(forResource: "xdrip", withExtension: "momd")
                ?? Bundle.main.url(forResource: "xdrip", withExtension: "momd")
        )
        let v32URL = momdURL.appendingPathComponent("xdrip v32.mom")
        let v32Model = try XCTUnwrap(NSManagedObjectModel(contentsOf: v32URL))
        let currentModel = try managedObjectModel()
        XCTAssertNil(v32Model.entitiesByName["Sibionics2"])
        XCTAssertNotNil(currentModel.entitiesByName["Sibionics2"])

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sibionics2Migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("v32.sqlite")

        let oldCoordinator = NSPersistentStoreCoordinator(managedObjectModel: v32Model)
        let oldStore = try oldCoordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: storeURL,
            options: nil
        )
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = oldCoordinator
        let oldPeripheral = NSEntityDescription.insertNewObject(
            forEntityName: "BLEPeripheral",
            into: oldContext
        )
        oldPeripheral.setValue("legacy-v32-address", forKey: "address")
        oldPeripheral.setValue("Legacy peripheral", forKey: "name")
        oldPeripheral.setValue(true, forKey: "shouldconnect")
        oldPeripheral.setValue(true, forKey: "webOOPEnabled")
        oldPeripheral.setValue(false, forKey: "parameterUpdateNeededAtNextConnect")
        try oldContext.save()
        oldContext.reset()
        try oldCoordinator.remove(oldStore)

        let migratedCoordinator = NSPersistentStoreCoordinator(managedObjectModel: currentModel)
        try migratedCoordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: storeURL,
            options: [
                NSMigratePersistentStoresAutomaticallyOption: true,
                NSInferMappingModelAutomaticallyOption: true
            ]
        )
        let migratedContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        migratedContext.persistentStoreCoordinator = migratedCoordinator
        let request = NSFetchRequest<NSManagedObject>(entityName: "BLEPeripheral")
        let records = try migratedContext.fetch(request)
        let migrated = try XCTUnwrap(records.first)
        XCTAssertEqual(migrated.value(forKey: "address") as? String, "legacy-v32-address")
        XCTAssertEqual(migrated.value(forKey: "name") as? String, "Legacy peripheral")
        XCTAssertEqual(migrated.value(forKey: "shouldconnect") as? Bool, true)
        XCTAssertNil(migrated.value(forKey: "sibionics2"))
    }

    func testV33PersistentStoreDefaultsExistingSibionicsToVariantTwo() throws {
        let bundle = Bundle(for: BLEPeripheral.self)
        let momdURL = try XCTUnwrap(
            bundle.url(forResource: "xdrip", withExtension: "momd")
                ?? Bundle.main.url(forResource: "xdrip", withExtension: "momd")
        )
        // The fork's first Sibionics model, kept under its own name after the upstream
        // v33 merge so installed fork builds still migrate to the current model.
        let v33URL = momdURL.appendingPathComponent("xdrip v33 Sibionics.mom")
        let v33Model = try XCTUnwrap(NSManagedObjectModel(contentsOf: v33URL))
        let currentModel = try managedObjectModel()
        XCTAssertNil(v33Model.entitiesByName["Sibionics2"]?.attributesByName["sensorVariant"])
        XCTAssertNotNil(currentModel.entitiesByName["Sibionics2"])

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sibionics2Migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("v33.sqlite")

        let oldCoordinator = NSPersistentStoreCoordinator(managedObjectModel: v33Model)
        let oldStore = try oldCoordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: storeURL,
            options: nil
        )
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = oldCoordinator
        let oldPeripheral = NSEntityDescription.insertNewObject(
            forEntityName: "BLEPeripheral",
            into: oldContext
        )
        oldPeripheral.setValue("legacy-v33-address", forKey: "address")
        oldPeripheral.setValue("Legacy peripheral", forKey: "name")
        oldPeripheral.setValue(true, forKey: "shouldconnect")
        oldPeripheral.setValue(true, forKey: "webOOPEnabled")
        oldPeripheral.setValue(false, forKey: "parameterUpdateNeededAtNextConnect")
        let oldSensor = NSEntityDescription.insertNewObject(forEntityName: "Sibionics2", into: oldContext)
        oldSensor.setValue(oldPeripheral, forKey: "blePeripheral")
        try oldContext.save()
        oldContext.reset()
        try oldCoordinator.remove(oldStore)

        let migratedCoordinator = NSPersistentStoreCoordinator(managedObjectModel: currentModel)
        try migratedCoordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: storeURL,
            options: [
                NSMigratePersistentStoresAutomaticallyOption: true,
                NSInferMappingModelAutomaticallyOption: true
            ]
        )
        let migratedContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        migratedContext.persistentStoreCoordinator = migratedCoordinator
        let request = NSFetchRequest<NSManagedObject>(entityName: "BLEPeripheral")
        let records = try migratedContext.fetch(request)
        let migrated = try XCTUnwrap(records.first)
        XCTAssertEqual(migrated.value(forKey: "address") as? String, "legacy-v33-address")
        XCTAssertEqual(migrated.value(forKey: "name") as? String, "Legacy peripheral")
        XCTAssertEqual(migrated.value(forKey: "shouldconnect") as? Bool, true)
        let migratedSensor = try XCTUnwrap(migrated.value(forKey: "sibionics2") as? Sibionics2)
        XCTAssertEqual(migratedSensor.sensorVariant, 2)
        XCTAssertEqual(migratedSensor.variant, .sibionics2)
        XCTAssertEqual(migratedSensor.bluetoothPeripheralType(), .Sibionics2Type)
    }

    func testFirstConnectUsesOnlySibionics2AdvertisedName() {
        XCTAssertTrue(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "P123ABCD",
            storedAddress: nil,
            peripheralAddress: "first-device"
        ))
        XCTAssertTrue(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "p123-ABCD_56",
            storedAddress: nil,
            peripheralAddress: "first-device"
        ))
        for name in ["GS3-12345", "GKS2-ABCDE", "GS1ECO", "SiBionics 2", "Dexcom G7"] {
            XCTAssertFalse(CGMSibionics2Transmitter.canAdoptPeripheral(
                advertisedName: name,
                storedAddress: nil,
                peripheralAddress: "first-device"
            ), "Unexpected first connection to \(name)")
        }

        XCTAssertTrue(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "Renamed sensor",
            storedAddress: "saved-address",
            peripheralAddress: "saved-address"
        ))
        XCTAssertFalse(CGMSibionics2Transmitter.canAdoptPeripheral(
            advertisedName: "P123ABCD",
            storedAddress: "saved-address",
            peripheralAddress: "different-device"
        ))
    }

    func testReconnectSuppressesStoredIndexesAndBackfillsMissingReadings() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-A"
        let preparedProcessor = processor(through: 127, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 127,
                processorSnapshot: preparedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )

        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let receivedAt = sensorStartDate.addingTimeInterval(20_000)
        let readings = [
            rows[129].reading(sensorStartDate: sensorStartDate),
            rows[127].reading(sensorStartDate: sensorStartDate),
            rows[128].reading(sensorStartDate: sensorStartDate),
            rows[128].reading(sensorStartDate: sensorStartDate),
            rows[129].reading(sensorStartDate: sensorStartDate)
        ]
        let delivered = batchProcessor.process(readings, receivedAt: receivedAt)

        XCTAssertEqual(delivered.count, 3)
        guard delivered.count == 3 else { return }
        XCTAssertEqual(delivered.map(\.timeStamp), [
            rows[129].reading(sensorStartDate: sensorStartDate).eventTime,
            rows[128].reading(sensorStartDate: sensorStartDate).eventTime,
            rows[127].reading(sensorStartDate: sensorStartDate).eventTime
        ])
        XCTAssertEqual(delivered[0].glucoseLevelRaw, 64.8, accuracy: 0.0001)
        XCTAssertNil(delivered[0].backfilledAt)
        XCTAssertEqual(delivered[1].backfilledAt, receivedAt)
        XCTAssertEqual(delivered[2].backfilledAt, receivedAt)
        XCTAssertTrue(delivered.allSatisfy { $0.glucoseLevelRaw.isFinite && $0.glucoseLevelRaw > 0 })
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 130)

        var reconnected = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let afterReconnect = reconnected.process([
            rows[129].reading(sensorStartDate: sensorStartDate),
            rows[129].reading(index: 131, sensorStartDate: sensorStartDate)
        ], receivedAt: receivedAt.addingTimeInterval(60))
        XCTAssertEqual(afterReconnect.map(\.timeStamp), [
            rows[129].reading(index: 131, sensorStartDate: sensorStartDate).eventTime
        ])
        XCTAssertNil(afterReconnect.first?.backfilledAt)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 131)
    }

    func testMissingProcessorSnapshotClearsProgressAndReplaysEarlyHistory() throws {
        try assertIncompleteSnapshotCanReplayEarlyHistory(snapshot: nil, address: "sensor-missing-snapshot")
    }

    func testRejectedProcessorSnapshotClearsProgressAndReplaysEarlyHistory() throws {
        try assertIncompleteSnapshotCanReplayEarlyHistory(snapshot: Data([0xFF, 0x00]), address: "sensor-rejected-snapshot")
    }

    /// A Sibionics 2 was seen to stand at one minute index for almost five days and then count on from it.
    private let countingPause: TimeInterval = 4 * 24 * 60 * 60 + 22 * 60 * 60

    /// Minute `index` of a sensor that stood still for `countingPause` after minute `stoppedAt`.
    private func pausedReading(_ index: Int, stoppedAt: Int, rows: [FixtureRow]) -> Sibionics2RawReading {
        rows[index - 1].reading(
            eventTime: sensorStartDate.addingTimeInterval(TimeInterval(index * 60) + (index > stoppedAt ? countingPause : 0)),
            sensorStartDate: sensorStartDate
        )
    }

    private func savedSession(
        through index: Int, rows: [FixtureRow], address: String, stateStore: Sibionics2ReadingStateStore
    ) {
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: UInt16(index),
                processorSnapshot: processor(through: index, rows: rows).snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )
    }

    private func reconnectedProcessor(
        _ address: String, _ stateStore: Sibionics2ReadingStateStore
    ) -> Sibionics2ReadingBatchProcessor {
        Sibionics2ReadingBatchProcessor(deviceIdentifier: address, stateStore: stateStore,
                                        processor: Sibionics2GlucoseProcessor(sensitivity: 1.44))
    }

    func testSensorThatStoppedCountingKeepsItsSession() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "counting-pause"
        savedSession(through: 20, rows: rows, address: address, stateStore: stateStore)

        // The sensor answers from the saved index on; minute 21 comes days after minute 20.
        var subject = reconnectedProcessor(address, stateStore)
        let page = (20...30).map { pausedReading($0, stoppedAt: 20, rows: rows) }
        XCTAssertEqual(subject.process(page, receivedAt: page[10].eventTime).map(\.timeStamp),
                       page.dropFirst().reversed().map(\.eventTime))

        // The next connection starts with the saved minute again, which is now days later than
        // the session start and its index say.
        subject = reconnectedProcessor(address, stateStore)
        let next = [30, 31].map { pausedReading($0, stoppedAt: 20, rows: rows) }
        XCTAssertEqual(subject.process(next, receivedAt: next[1].eventTime).map(\.timeStamp), [next[1].eventTime])
        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 31)
        XCTAssertEqual(stateStore.load(for: address)?.sensorStartDate, sensorStartDate)

        // A minute further on while others are still missing keeps what is known about the saved one.
        let live = pausedReading(40, stoppedAt: 20, rows: rows)
        XCTAssertTrue(subject.process([live], receivedAt: live.eventTime).isEmpty)
        subject = reconnectedProcessor(address, stateStore)
        let rest = (31...40).map { pausedReading($0, stoppedAt: 20, rows: rows) }
        XCTAssertEqual(subject.process(rest, receivedAt: live.eventTime).count, 9)
        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.sensorStartDate, sensorStartDate)
    }

    func testLiveMinuteAfterACountingPauseAsksOnlyForTheMissingMinutes() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "counting-pause-gap"
        savedSession(through: 20, rows: rows, address: address, stateStore: stateStore)
        var subject = reconnectedProcessor(address, stateStore)

        let live = pausedReading(40, stoppedAt: 20, rows: rows)
        XCTAssertTrue(subject.process([live], receivedAt: live.eventTime).isEmpty)
        XCTAssertTrue(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 20)
        XCTAssertEqual(stateStore.load(for: address)?.replayTargetIndex, 40)
        XCTAssertEqual(stateStore.load(for: address)?.sensorStartDate, sensorStartDate)
    }

    /// The state a build that took the pause for a new sensor was left in while it read the sensor again
    /// and again: waiting for history, with a session start worked out from a minute after the pause.
    func testHistoryReadAcrossACountingPauseEndsAfterOnePass() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "counting-pause-loop"
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: nil,
                processorSnapshot: Sibionics2GlucoseProcessor(sensitivity: 1.44).snapshot(),
                sensorStartDate: sensorStartDate.addingTimeInterval(countingPause),
                replayTargetIndex: 121
            ),
            for: address
        )
        var subject = reconnectedProcessor(address, stateStore)
        let history = (1...121).map { pausedReading($0, stoppedAt: 100, rows: rows) }
        let receivedAt = history[120].eventTime

        XCTAssertEqual(subject.process(Array(history[0..<100]), receivedAt: receivedAt).first?.timeStamp,
                       history[99].eventTime)
        XCTAssertEqual(subject.state?.sensorStartDate, sensorStartDate,
                       "The first minute of the history says when the session began")
        XCTAssertEqual(subject.process(Array(history[100...]), receivedAt: receivedAt).count, 21)
        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 121)

        subject = reconnectedProcessor(address, stateStore)
        XCTAssertTrue(subject.process([history[120]], receivedAt: receivedAt).isEmpty)
        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 121)
        XCTAssertEqual(stateStore.load(for: address)?.sensorStartDate, sensorStartDate)
    }

    /// An earlier build could also save a minute from after the pause together with the old session start.
    func testSavedMinuteFromAfterACountingPauseRecovers() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "counting-pause-old-state"
        savedSession(through: 120, rows: rows, address: address, stateStore: stateStore)
        var subject = reconnectedProcessor(address, stateStore)
        let history = (1...121).map { pausedReading($0, stoppedAt: 100, rows: rows) }
        let receivedAt = history[120].eventTime

        _ = subject.process([history[119], history[120]], receivedAt: receivedAt)
        _ = subject.process(Array(history[0..<100]), receivedAt: receivedAt)
        _ = subject.process(Array(history[100...]), receivedAt: receivedAt)

        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 121)
        XCTAssertEqual(stateStore.load(for: address)?.sensorStartDate, sensorStartDate)
        XCTAssertTrue(subject.process([history[120]], receivedAt: receivedAt).isEmpty)
        XCTAssertFalse(subject.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 121)
    }

    func testNewSessionSeenAtTheSavedIndexRequestsHistoryReplayFromZero() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-reset-above-saved-index"
        savedSession(through: 5, rows: rows, address: address, stateStore: stateStore)
        var batchProcessor = reconnectedProcessor(address, stateStore)
        let newSessionStart = sensorStartDate.addingTimeInterval(30 * 24 * 60 * 60)
        // Asked for minute 5 on, a sensor that was reset long ago sends the new session's minutes.
        let page = rows[4..<20].map { $0.reading(sensorStartDate: newSessionStart) }

        XCTAssertTrue(batchProcessor.process(page, receivedAt: page[15].eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)
        let pendingState = try XCTUnwrap(batchProcessor.state)
        XCTAssertNil(pendingState.lastDeliveredIndex)
        XCTAssertEqual(pendingState.sensorStartDate, newSessionStart)
        XCTAssertEqual(
            pendingState.processorSnapshot,
            Sibionics2GlucoseProcessor(sensitivity: 1.44).snapshot()
        )
        XCTAssertNil(stateStore.load(for: address)?.lastDeliveredIndex)

        let earlyHistory = rows.prefix(20).map { $0.reading(sensorStartDate: newSessionStart) }
        _ = batchProcessor.process(earlyHistory, receivedAt: newSessionStart.addingTimeInterval(30 * 60))
        XCTAssertFalse(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 20)
        XCTAssertEqual(batchProcessor.state?.sensorStartDate, newSessionStart)
    }

    func testResetSensorAnsweringAnOldIndexWithItsCurrentMinuteStartsANewSession() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-reset-current-minute"
        savedSession(through: 127, rows: rows, address: address, stateStore: stateStore)
        var batchProcessor = reconnectedProcessor(address, stateStore)
        let newSessionStart = sensorStartDate.addingTimeInterval(30 * 24 * 60 * 60)
        let current = rows[19].reading(sensorStartDate: newSessionStart)

        XCTAssertTrue(batchProcessor.process([current], receivedAt: current.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)
        XCTAssertNil(batchProcessor.state?.lastDeliveredIndex)
        XCTAssertEqual(batchProcessor.state?.sensorStartDate, newSessionStart)
        XCTAssertEqual(batchProcessor.state?.replayTargetIndex, 20)
    }

    func testResetDuringTheFirstHistoryDownloadDropsTheOldRequest() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var batchProcessor = reconnectedProcessor("sensor-reset-while-downloading", stateStore)
        let late = rows[129].reading(sensorStartDate: sensorStartDate)
        XCTAssertTrue(batchProcessor.process([late], receivedAt: late.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)

        let newSessionStart = sensorStartDate.addingTimeInterval(30 * 24 * 60 * 60)
        let page = rows.prefix(20).map { $0.reading(sensorStartDate: newSessionStart) }
        XCTAssertEqual(batchProcessor.process(page, receivedAt: page[19].eventTime).first?.timeStamp,
                       page[19].eventTime)
        XCTAssertFalse(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 20)
        XCTAssertEqual(batchProcessor.state?.sensorStartDate, newSessionStart)
    }

    func testFirstConnectionToAgedSensorRequestsEarlyHistoryBeforeAdvancingCursor() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "cold-attach-aged-sensor"
        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )

        let lateReading = rows[49].reading(index: 25_298, sensorStartDate: sensorStartDate)
        XCTAssertTrue(batchProcessor.process([lateReading], receivedAt: lateReading.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)
        XCTAssertNil(batchProcessor.state?.lastDeliveredIndex)
        XCTAssertNil(stateStore.load(for: address)?.lastDeliveredIndex)

        let firstPage = rows.prefix(50).map { $0.reading(sensorStartDate: sensorStartDate) }
        let delivered = batchProcessor.process(firstPage, receivedAt: lateReading.eventTime)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay,
                      "A partial history page must request the next page until index 25,298")
        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 50)
        XCTAssertEqual(delivered.first?.timeStamp,
                       rows[49].reading(sensorStartDate: sensorStartDate).eventTime)

        XCTAssertTrue(batchProcessor.process([firstPage[49]], receivedAt: lateReading.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay,
                      "A duplicate history page must not cancel replay")
        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 50)

        // A new transmitter is created after an app restart while the sensor's history
        // is still being replayed. It must retain the original live index as its target.
        var resumedProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        XCTAssertTrue(resumedProcessor.requiresHistoryReplay)
        let secondPage = rows.dropFirst(50).prefix(50).map { $0.reading(sensorStartDate: sensorStartDate) }
        _ = resumedProcessor.process(secondPage, receivedAt: lateReading.eventTime)
        XCTAssertTrue(resumedProcessor.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 100)
        XCTAssertEqual(stateStore.load(for: address)?.replayTargetIndex, 25_298)
    }

    func testPendingReplayTargetSurvivesRestartBeforeFirstHistoryPage() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "pending-replay-target"
        var subject = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address, stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        for index in [25_298, 25_300] {
            let reading = rows[49].reading(index: index, sensorStartDate: sensorStartDate)
            XCTAssertTrue(subject.process([reading], receivedAt: reading.eventTime).isEmpty)
        }
        XCTAssertNil(stateStore.load(for: address)?.lastDeliveredIndex)
        XCTAssertEqual(stateStore.load(for: address)?.replayTargetIndex, 25_300)
        let resumed = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address, stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        XCTAssertTrue(resumed.requiresHistoryReplay)
        XCTAssertEqual(resumed.state?.replayTargetIndex, 25_300)
    }

    func testSibionics2DiscoverySearchMatchesSensorName() {
        XCTAssertTrue(Sibionics2DeviceIdentity.matchesSearch(name: "P225044UHA", query: "225044"))
        XCTAssertTrue(Sibionics2DeviceIdentity.matchesSearch(name: "P225044UHA", query: "  p225 "))
        XCTAssertTrue(Sibionics2DeviceIdentity.matchesSearch(name: "P225044UHA", query: ""))
        XCTAssertFalse(Sibionics2DeviceIdentity.matchesSearch(name: "P225044UHA", query: "0401671K"))
    }

    func testMissingHistoryMinuteCannotAdvanceExactAlgorithmCursor() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "missing-minute"
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 5,
                processorSnapshot: processor(through: 5, rows: rows).snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )
        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let afterGap = rows[7].reading(sensorStartDate: sensorStartDate)
        XCTAssertTrue(batchProcessor.process([afterGap], receivedAt: afterGap.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 5)

        XCTAssertEqual(stateStore.load(for: address)?.replayTargetIndex, 8)
        batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        XCTAssertTrue(batchProcessor.requiresHistoryReplay,
                      "Restarting before the missing page arrives must preserve the replay target")

        let duplicate = rows[4].reading(sensorStartDate: sensorStartDate)
        XCTAssertTrue(batchProcessor.process([duplicate], receivedAt: afterGap.eventTime).isEmpty)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay,
                      "A duplicate before the gap must not cancel history recovery")
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 5)

        // An in-page gap publishes only its contiguous prefix, leaving the
        // missing index available for the next history request.
        let partial = batchProcessor.process(
            [rows[5].reading(sensorStartDate: sensorStartDate), afterGap],
            receivedAt: afterGap.eventTime
        )
        XCTAssertEqual(partial.count, 1)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 6)

        let nextPage = batchProcessor.process(
            [rows[6].reading(sensorStartDate: sensorStartDate)],
            receivedAt: afterGap.eventTime
        )
        XCTAssertEqual(nextPage.count, 1)
        XCTAssertTrue(batchProcessor.requiresHistoryReplay,
                      "A short contiguous page must request the remaining minute")
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 7)

        let recovered = batchProcessor.process([afterGap], receivedAt: afterGap.eventTime)
        XCTAssertEqual(recovered.count, 1)
        XCTAssertFalse(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 8)
    }

    func testGrowingIndexWithClockDriftDoesNotEraseAValidAlgorithmSnapshot() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "clock-drift"
        let preparedProcessor = processor(through: 127, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 127,
                processorSnapshot: preparedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )

        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let current = rows[127].reading(
            eventTime: sensorStartDate.addingTimeInterval(128 * 60 + 45 * 60),
            sensorStartDate: sensorStartDate
        )
        let delivered = batchProcessor.process([current], receivedAt: current.eventTime)
        XCTAssertFalse(delivered.isEmpty)
        XCTAssertFalse(batchProcessor.requiresHistoryReplay)
        XCTAssertEqual(batchProcessor.state?.lastDeliveredIndex, 128)
        XCTAssertEqual(batchProcessor.state?.sensorStartDate, sensorStartDate)
    }

    func testIndexResetStartsANewSensorSessionAndClearsProcessorState() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-reset"
        let preparedProcessor = processor(through: 127, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 127,
                processorSnapshot: preparedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )

        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let newSessionStart = sensorStartDate.addingTimeInterval(30 * 24 * 60 * 60)
        let firstReading = rows[0].reading(
            eventTime: newSessionStart.addingTimeInterval(60),
            sensorStartDate: newSessionStart
        )
        XCTAssertTrue(batchProcessor.process([firstReading], receivedAt: newSessionStart).isEmpty)

        let resetState = try XCTUnwrap(stateStore.load(for: address))
        XCTAssertEqual(resetState.lastDeliveredIndex, 1)
        XCTAssertEqual(resetState.sensorStartDate, newSessionStart)

        var freshProcessor = Sibionics2GlucoseProcessor(sensitivity: 1.44)
        _ = freshProcessor.process(firstReading, mode: .replay)
        XCTAssertEqual(resetState.processorSnapshot, freshProcessor.snapshot())
    }

    func testStateStoreRestoresIndexAndProcessorSnapshotPerPeripheralAddress() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let addressA = "saved-sensor-A"
        let addressB = "saved-sensor-B"
        var continuedProcessor = processor(through: 129, rows: rows)
        let processorForB = processor(through: 5, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 129,
                processorSnapshot: continuedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: addressA
        )
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 5,
                processorSnapshot: processorForB.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: addressB
        )

        var restored = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: addressA,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let reading = rows[129].reading(sensorStartDate: sensorStartDate)
        let receivedAt = sensorStartDate.addingTimeInterval(20_000)
        let delivered = restored.process([reading], receivedAt: receivedAt)
        let uninterrupted = try XCTUnwrap(
            continuedProcessor.process(reading, mode: .live)
        )

        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered[0].timeStamp, reading.eventTime)
        XCTAssertEqual(delivered[0].glucoseLevelRaw, uninterrupted.glucoseMgDl, accuracy: 0.0001)
        XCTAssertEqual(delivered[0].glucoseLevelRaw, 64.8, accuracy: 0.0001)
        XCTAssertEqual(stateStore.load(for: addressA)?.lastDeliveredIndex, 130)
        XCTAssertEqual(stateStore.load(for: addressB)?.lastDeliveredIndex, 5)

        stateStore.clear(for: addressA)
        XCTAssertNil(stateStore.load(for: addressA))
        XCTAssertEqual(stateStore.load(for: addressB)?.lastDeliveredIndex, 5)
    }

    func testMalformedOrInvalidEntriesNeverReachGlucoseData() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-invalid-input"
        let preparedProcessor = processor(through: 129, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 129,
                processorSnapshot: preparedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )
        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )

        let invalidRaw = rows[129].reading(index: 131, rawMmol: .nan, sensorStartDate: sensorStartDate)
        let nonPositiveRaw = rows[129].reading(index: 132, rawMmol: 0, sensorStartDate: sensorStartDate)
        let delivered = batchProcessor.process([
            invalidRaw,
            nonPositiveRaw,
            rows[129].reading(sensorStartDate: sensorStartDate)
        ], receivedAt: sensorStartDate.addingTimeInterval(20_000))

        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered.first?.timeStamp, rows[129].reading(sensorStartDate: sensorStartDate).eventTime)
        XCTAssertTrue(delivered.allSatisfy {
            $0.glucoseLevelRaw.isFinite && $0.glucoseLevelRaw > 0 && $0.glucoseLevelRaw <= 900
        })
        // Unusable minutes are skipped, not treated as missing history: the cursor
        // moves past them so the next page is accepted instead of stalling forever.
        XCTAssertEqual(stateStore.load(for: address)?.lastDeliveredIndex, 132)
        XCTAssertFalse(batchProcessor.requiresHistoryReplay)
    }
    func testDelegateDeliverySeamForwardsOnlyProcessedGlucoseAndSensorAge() throws {
        let rows = try fixtureRows()
        let (suiteName, defaults, stateStore) = try isolatedStateStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let address = "sensor-delegate-delivery"
        let preparedProcessor = processor(through: 129, rows: rows)
        stateStore.save(
            Sibionics2ReadingState(
                lastDeliveredIndex: 129,
                processorSnapshot: preparedProcessor.snapshot(),
                sensorStartDate: sensorStartDate
            ),
            for: address
        )

        var batchProcessor = Sibionics2ReadingBatchProcessor(
            deviceIdentifier: address,
            stateStore: stateStore,
            processor: Sibionics2GlucoseProcessor(sensitivity: 1.44)
        )
        let reading = rows[129].reading(sensorStartDate: sensorStartDate)
        let receivedAt = sensorStartDate.addingTimeInterval(3_600)
        let sensorAge = receivedAt.timeIntervalSince(sensorStartDate)
        let processed = batchProcessor.process([reading], receivedAt: receivedAt)
        let spy = CGMTransmitterDelegateSpy()
        let glucoseReceived = expectation(description: "delegate receives processed glucose")
        let newSensorDetected = expectation(description: "delegate receives new sensor start")
        spy.glucoseExpectation = glucoseReceived
        spy.newSensorExpectation = newSensorDetected

        XCTAssertEqual(processed.count, 1)
        let newSessionStart = sensorStartDate.addingTimeInterval(30 * 24 * 60 * 60)
        DispatchQueue.main.async {
            Sibionics2DelegateDelivery.deliver(
                processed,
                detectedNewSensor: false,
                sensorStartDate: nil,
                sensorAge: sensorAge,
                to: spy
            )
            Sibionics2DelegateDelivery.deliver(
                [],
                detectedNewSensor: true,
                sensorStartDate: newSessionStart,
                sensorAge: nil,
                to: spy
            )
        }
        wait(for: [glucoseReceived, newSensorDetected], timeout: 2)

        XCTAssertEqual(spy.receivedGlucoseData.count, 1)
        XCTAssertEqual(spy.receivedGlucoseData[0].count, 1)
        XCTAssertEqual(spy.receivedGlucoseData[0][0].timeStamp, reading.eventTime)
        XCTAssertEqual(spy.receivedGlucoseData[0][0].glucoseLevelRaw, 64.8, accuracy: 0.0001)
        XCTAssertEqual(spy.receivedSensorAges.count, 1)
        XCTAssertEqual(spy.receivedSensorAges[0], 3_600)
        XCTAssertEqual(spy.newSensorStartDates.count, 1)
        XCTAssertEqual(spy.newSensorStartDates[0], newSessionStart)

        let invalidReading = rows[129].reading(
            index: 131,
            rawMmol: .nan,
            sensorStartDate: sensorStartDate
        )
        let invalidProcessed = batchProcessor.process([invalidReading], receivedAt: receivedAt)
        XCTAssertTrue(invalidProcessed.isEmpty)
        let invalidAndEmptyDeliveriesCompleted = expectation(description: "invalid and empty outputs are ignored")
        DispatchQueue.main.async {
            Sibionics2DelegateDelivery.deliver(
                invalidProcessed,
                detectedNewSensor: false,
                sensorStartDate: nil,
                sensorAge: nil,
                to: spy
            )
            Sibionics2DelegateDelivery.deliver(
                [GlucoseData(timeStamp: reading.eventTime, glucoseLevelRaw: .nan)],
                detectedNewSensor: false,
                sensorStartDate: nil,
                sensorAge: nil,
                to: spy
            )
            Sibionics2DelegateDelivery.deliver(
                [],
                detectedNewSensor: false,
                sensorStartDate: nil,
                sensorAge: nil,
                to: spy
            )
            invalidAndEmptyDeliveriesCompleted.fulfill()
        }
        wait(for: [invalidAndEmptyDeliveriesCompleted], timeout: 2)

        XCTAssertEqual(spy.receivedGlucoseData.count, 1)
        XCTAssertEqual(spy.receivedSensorAges.count, 1)
        XCTAssertEqual(spy.newSensorStartDates.count, 1)
    }

    // MARK: - calibration of direct sensors (iCan, AiDex, Anytime, Ottai) and calibration deletion
    //
    // The expected numbers come from a Python port of the weighted fit (`calculateWLS`, `slopeOOBHandler`,
    // `calculateWeight`, `check`) run with the slope limits of `Sibionics2XDripCalibrator`: the limits hold
    // the slope at 1, so a fingerstick is a plain offset `bg - sensor value`; equal sensor values give 0 / 0 (NaN).

    private func calibrationRow(
        _ context: NSManagedObjectContext, sensor: Sensor, at date: Date, bg: Double, sensorValue: Double,
        confidence: Double = 1, slope: Double = 1, intercept: Double? = nil
    ) -> Calibration {
        Calibration(
            timeStamp: date, sensor: sensor, bg: bg, rawValue: sensorValue, adjustedRawValue: sensorValue,
            sensorConfidence: confidence, rawTimeStamp: date, slope: slope, intercept: intercept ?? (bg - sensorValue),
            distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: sensorValue, slopeConfidence: confidence,
            deviceName: nil, nsManagedObjectContext: context
        )
    }

    func testNoCalibratorRowsAreRecognisedAsPlaceholders() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        var readings: [BgReading] = []
        let (placeholder, _) = NoCalibrator().initialCalibration(
            firstCalibrationBgValue: 110, firstCalibrationTimeStamp: sensorStartDate.addingTimeInterval(3600),
            secondCalibrationBgValue: 110, sensor: sensor, lastBgReadingsWithCalculatedValue0AndForSensor: &readings,
            deviceName: nil, nsManagedObjectContext: context
        )
        XCTAssertEqual(try XCTUnwrap(placeholder).isNoCalibratorPlaceholder, true)

        var history: [Calibration] = []
        let real = calibrationRow(context, sensor: sensor, at: sensorStartDate.addingTimeInterval(7200), bg: 110, sensorValue: 100)
        let second = try XCTUnwrap(NoCalibrator().createNewCalibration(
            bgValue: 120, lastBgReading: nil, sensor: sensor, lastCalibrationsForActiveSensorInLastXDays: &history,
            firstCalibration: real, deviceName: nil, nsManagedObjectContext: context
        ))
        XCTAssertTrue(second.isNoCalibratorPlaceholder)
        XCTAssertFalse(real.isNoCalibratorPlaceholder)
    }

    func testXDripInitialCalibrationOfLegacyReadingsIsAnOffset() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-172_800), nsManagedObjectContext: context)
        func reading(_ raw: Double, secondsAgo: TimeInterval) -> BgReading {
            BgReading(timeStamp: now.addingTimeInterval(-secondsAgo), sensor: sensor, calibration: nil, rawData: raw,
                      deviceName: nil, nsManagedObjectContext: context)
        }
        // Readings stored while `NoCalibrator` handled the sensor: no age adjusted value, a calculated value.
        let latest = reading(100.9, secondsAgo: 60)
        let previous = reading(101.2, secondsAgo: 240)
        let older = reading(101.0, secondsAgo: 420)
        for item in [latest, previous, older] { item.calculatedValue = item.rawData }
        latest.calculatedValue = 0
        previous.calculatedValue = 0
        var readings = [latest, previous, older]

        let (first, second) = XDripInitial.run(context: context, sensor: sensor, now: now, readings: &readings)
        let firstCalibration = try XCTUnwrap(first)
        let secondCalibration = try XCTUnwrap(second)
        // Python port: first (1, 9.099999999999994), second (1.0, 8.799999999999997)
        XCTAssertEqual(firstCalibration.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(firstCalibration.intercept, 9.1, accuracy: 1e-9)
        XCTAssertEqual(secondCalibration.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(secondCalibration.intercept, 8.8, accuracy: 1e-9)
        XCTAssertEqual(latest.calculatedValue, 110, accuracy: 1e-9)
        XCTAssertEqual(previous.calculatedValue, 101.2 + 9.1, accuracy: 1e-9)
        XCTAssertEqual(older.calculatedValue, 101.0, accuracy: 1e-9)
    }

    func testXDripInitialCalibrationWithRepeatedSensorValueHasNoNaN() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-172_800), nsManagedObjectContext: context)
        func reading(_ secondsAgo: TimeInterval) -> BgReading {
            BgReading(timeStamp: now.addingTimeInterval(-secondsAgo), sensor: sensor, calibration: nil, rawData: 100.9,
                      deviceName: nil, nsManagedObjectContext: context)
        }
        let latest = reading(60)
        let previous = reading(240)
        let older = reading(420)
        older.calculatedValue = 100.9
        var readings = [latest, previous, older]

        let (first, second) = XDripInitial.run(context: context, sensor: sensor, now: now, readings: &readings)
        let firstCalibration = try XCTUnwrap(first)
        let secondCalibration = try XCTUnwrap(second)
        // Python port: the second fit is 0 / 0 (NaN, NaN) when the two sensor values are equal.
        XCTAssertEqual(firstCalibration.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(firstCalibration.intercept, 9.1, accuracy: 1e-9)
        XCTAssertEqual(secondCalibration.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(secondCalibration.intercept, 9.1, accuracy: 1e-9)
        XCTAssertEqual(latest.calculatedValue, 110, accuracy: 1e-9)
        XCTAssertEqual(previous.calculatedValue, 110, accuracy: 1e-9)
    }

    /// Runs `initialCalibration` the way the coordinator does for a fingerstick of 110 mg/dL.
    private enum XDripInitial {
        static func run(
            context: NSManagedObjectContext, sensor: Sensor, now: Date, readings: inout [BgReading]
        ) -> (Calibration?, Calibration?) {
            Sibionics2XDripCalibrator(name: "FactoryValueXDripCalibrator").initialCalibration(
                firstCalibrationBgValue: 110, firstCalibrationTimeStamp: now.addingTimeInterval(-300),
                secondCalibrationBgValue: 110, sensor: sensor, lastBgReadingsWithCalculatedValue0AndForSensor: &readings,
                deviceName: nil, nsManagedObjectContext: context
            )
        }
    }

    func testXDripNewCalibrationAgainstLegacyReadingMovesTheValue() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-259_200), nsManagedObjectContext: context)
        let first = calibrationRow(context, sensor: sensor, at: now.addingTimeInterval(-7200), bg: 110, sensorValue: 100)
        let second = calibrationRow(context, sensor: sensor, at: now.addingTimeInterval(-6900), bg: 110, sensorValue: 100)
        // Python port, sensor value 104: slope 1.0, intercept -9.0
        let reading = BgReading(timeStamp: now.addingTimeInterval(-30), sensor: sensor, calibration: second,
                                rawData: 104, deviceName: nil, nsManagedObjectContext: context)
        reading.calculatedValue = 114
        XCTAssertEqual(reading.ageAdjustedRawValue, 0)
        var history = [second, first]
        let added = try XCTUnwrap(Sibionics2XDripCalibrator().createNewCalibration(
            bgValue: 95, lastBgReading: reading, sensor: sensor, lastCalibrationsForActiveSensorInLastXDays: &history,
            firstCalibration: first, deviceName: nil, nsManagedObjectContext: context
        ))
        XCTAssertEqual(added.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(added.intercept, -9, accuracy: 1e-9)
        XCTAssertEqual(reading.calculatedValue, 95, accuracy: 1e-9)
    }

    func testXDripNewCalibrationWithRepeatedSensorValueKeepsTheFingerstick() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-259_200), nsManagedObjectContext: context)
        let first = calibrationRow(context, sensor: sensor, at: now.addingTimeInterval(-7200), bg: 110, sensorValue: 100)
        let second = calibrationRow(context, sensor: sensor, at: now.addingTimeInterval(-6900), bg: 110, sensorValue: 100)
        // Python port: with the sensor value 100 everywhere the fit is 0 / 0 (NaN, NaN).
        let reading = BgReading(timeStamp: now.addingTimeInterval(-30), sensor: sensor, calibration: second,
                                rawData: 100, deviceName: nil, nsManagedObjectContext: context)
        reading.calculatedValue = 110
        var history = [second, first]
        let added = try XCTUnwrap(Sibionics2XDripCalibrator().createNewCalibration(
            bgValue: 95, lastBgReading: reading, sensor: sensor, lastCalibrationsForActiveSensorInLastXDays: &history,
            firstCalibration: first, deviceName: nil, nsManagedObjectContext: context
        ))
        XCTAssertEqual(added.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(added.intercept, -5, accuracy: 1e-9)
        XCTAssertEqual(reading.calculatedValue, 95, accuracy: 1e-9)
        XCTAssertTrue(reading.c.isFinite)
    }

    func testXDripCalibrationNeedsAReading() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let now = Date()
        let sensor = Sensor(startDate: now.addingTimeInterval(-259_200), nsManagedObjectContext: context)
        let first = calibrationRow(context, sensor: sensor, at: now.addingTimeInterval(-7200), bg: 110, sensorValue: 100)
        var history = [first]
        XCTAssertNil(Sibionics2XDripCalibrator().createNewCalibration(
            bgValue: 95, lastBgReading: nil, sensor: sensor, lastCalibrationsForActiveSensorInLastXDays: &history,
            firstCalibration: first, deviceName: nil, nsManagedObjectContext: context
        ))
        var one: [BgReading] = []
        let result = Sibionics2XDripCalibrator().initialCalibration(
            firstCalibrationBgValue: 110, firstCalibrationTimeStamp: now.addingTimeInterval(-300),
            secondCalibrationBgValue: 110, sensor: sensor, lastBgReadingsWithCalculatedValue0AndForSensor: &one,
            deviceName: nil, nsManagedObjectContext: context
        )
        XCTAssertNil(result.firstCalibration)
        XCTAssertNil(result.secondCalibration)
    }

    private struct RemovalFixture {
        let sensor: Sensor
        let first: Calibration
        let second: Calibration
        let beforeAny: BgReading
        let afterFirst: BgReading
        let afterSecond: BgReading
        let lastReading: BgReading
    }

    /// First calibration at `base` (110 for the sensor value 100, intercept 10), second one hour later (130, intercept 30).
    private func removalFixture(_ context: NSManagedObjectContext) -> RemovalFixture {
        let base = sensorStartDate.addingTimeInterval(86_400)
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let first = calibrationRow(context, sensor: sensor, at: base, bg: 110, sensorValue: 100)
        let second = calibrationRow(context, sensor: sensor, at: base.addingTimeInterval(3600), bg: 130, sensorValue: 100)
        func reading(_ raw: Double, at offset: TimeInterval, calibration: Calibration?, value: Double) -> BgReading {
            let item = BgReading(timeStamp: base.addingTimeInterval(offset), sensor: sensor, calibration: calibration,
                                 rawData: raw, deviceName: nil, nsManagedObjectContext: context)
            item.calculatedValue = value
            item.ageAdjustedRawValue = raw
            return item
        }
        return RemovalFixture(
            sensor: sensor, first: first, second: second,
            beforeAny: reading(100, at: -60, calibration: nil, value: 100),
            afterFirst: reading(100, at: 60, calibration: first, value: 110),
            afterSecond: reading(100, at: 3660, calibration: second, value: 130),
            lastReading: reading(110, at: 3720, calibration: second, value: 140)
        )
    }

    func testRemovingTheLatestCalibrationFallsBackToTheEarlierOne() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()

        let outcome = Sibionics2CalibrationRemoval.remove(
            ids: [fixture.second.id], in: context, sensor: fixture.sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus)
        )
        XCTAssertEqual(outcome.removedCount, 1)
        XCTAssertEqual(outcome.recalculatedReadings.count, 2)
        // The store refuses to delete a calibration that a reading still points at: this save is the check.
        try context.save()

        XCTAssertEqual(fixture.beforeAny.calculatedValue, 100)
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 110)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 110, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 120, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calibration?.id, fixture.first.id)
        XCTAssertEqual(fixture.lastReading.calibration?.id, fixture.first.id)
        let stored = try context.fetch(NSFetchRequest<Calibration>(entityName: "Calibration"))
        XCTAssertEqual(stored.map { $0.id }, [fixture.first.id])
    }

    func testRemovingTheFirstCalibrationReturnsEarlierReadingsToTheSensorValue() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()

        let outcome = Sibionics2CalibrationRemoval.remove(
            ids: [fixture.first.id], in: context, sensor: fixture.sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus)
        )
        XCTAssertEqual(outcome.removedCount, 1)
        try context.save()

        // No calibration applied yet at this reading: it shows the sensor's own value again.
        XCTAssertEqual(fixture.beforeAny.calculatedValue, 100)
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 100, accuracy: 1e-9)
        XCTAssertNil(fixture.afterFirst.calibration)
        // The second calibration alone is the offset 130 - 100.
        XCTAssertEqual(fixture.second.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(fixture.second.intercept, 30, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 130, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 140, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calibration?.id, fixture.second.id)
    }

    func testRemovingAllCalibrationsAlsoRemovesRowsOlderThanTheListedHistory() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        // Far older than the four days the calibration screen lists: only a nil id set reaches it.
        let old = calibrationRow(
            context, sensor: fixture.sensor, at: sensorStartDate.addingTimeInterval(-40 * 86_400), bg: 90, sensorValue: 100
        )
        try context.save()

        let outcome = Sibionics2CalibrationRemoval.remove(
            ids: nil, in: context, sensor: fixture.sensor, profile: Sibionics2CalibrationProfile(mode: .xDripPlus)
        )
        XCTAssertEqual(outcome.removedCount, 3)
        XCTAssertEqual(outcome.earliestRemoved, old.timeStamp)
        try context.save()

        // Nothing applies any more: every reading shows the sensor's own value (the raw data of the fixture).
        XCTAssertEqual(fixture.beforeAny.calculatedValue, 100, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 100, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 100, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 110, accuracy: 1e-9)
        XCTAssertNil(fixture.afterSecond.calibration)
        XCTAssertNil(fixture.lastReading.calibration)
        XCTAssertTrue(try context.fetch(NSFetchRequest<Calibration>(entityName: "Calibration")).isEmpty)
    }

    func testRemovingOnlyPlaceholderRowsLeavesReadingsAlone() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(7200)
        let placeholder = calibrationRow(context, sensor: sensor, at: at, bg: 120, sensorValue: 120,
                                         confidence: 0, slope: 0, intercept: 0)
        XCTAssertTrue(placeholder.isNoCalibratorPlaceholder)
        let reading = BgReading(timeStamp: at.addingTimeInterval(60), sensor: sensor, calibration: placeholder,
                                rawData: 150, deviceName: nil, nsManagedObjectContext: context)
        reading.calculatedValue = 150
        try context.save()

        let outcome = Sibionics2CalibrationRemoval.remove(
            ids: [placeholder.id], in: context, sensor: sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus)
        )
        XCTAssertEqual(outcome.removedCount, 1)
        XCTAssertTrue(outcome.recalculatedReadings.isEmpty)
        try context.save()
        XCTAssertEqual(reading.calculatedValue, 150)
        XCTAssertNil(reading.calibration)
        XCTAssertTrue(try context.fetch(NSFetchRequest<Calibration>(entityName: "Calibration")).isEmpty)
    }

    func testRemovalIgnoresCalibrationsOfAnotherSensor() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        let other = Sensor(startDate: sensorStartDate.addingTimeInterval(10), nsManagedObjectContext: context)
        let foreign = calibrationRow(context, sensor: other, at: sensorStartDate.addingTimeInterval(90_000), bg: 100, sensorValue: 90)
        try context.save()

        let outcome = Sibionics2CalibrationRemoval.remove(
            ids: [foreign.id], in: context, sensor: fixture.sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus)
        )
        XCTAssertEqual(outcome.removedCount, 0)
        try context.save()
        XCTAssertEqual(try context.fetch(NSFetchRequest<Calibration>(entityName: "Calibration")).count, 3)
    }

    func testCalibrationListAfterDeletionPromotesTheNewestValidCalibration() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        func display(_ offset: TimeInterval, confidence: Double) -> SensorManagementCalibrationDisplay {
            SensorManagementCalibrationDisplay(calibrationRow(
                context, sensor: sensor, at: sensorStartDate.addingTimeInterval(offset), bg: 110, sensorValue: 100,
                confidence: confidence
            ))
        }
        let newest = display(3000, confidence: 1)
        let middle = display(2000, confidence: 1)
        let legacy = display(1000, confidence: 0)
        let history = [middle, legacy]

        let afterNewest = SensorManagementCalibrationList.removing([newest.id], current: newest, history: history)
        XCTAssertEqual(afterNewest.current?.id, middle.id)
        XCTAssertEqual(afterNewest.history.map { $0.id }, [legacy.id])

        let afterMiddle = SensorManagementCalibrationList.removing([middle.id], current: newest, history: history)
        XCTAssertEqual(afterMiddle.current?.id, newest.id)
        XCTAssertEqual(afterMiddle.history.map { $0.id }, [legacy.id])

        // A legacy row is never promoted to the current calibration.
        let afterBoth = SensorManagementCalibrationList.removing([newest.id, middle.id], current: newest, history: history)
        XCTAssertNil(afterBoth.current)
        XCTAssertEqual(afterBoth.history.map { $0.id }, [legacy.id])
    }

    // The calibration data screen. Its numbers come from `tools/calibration_data_reference.py`: with equal sensor values the
    // weighted fit has no solution, so a fingerstick is the plain offset `bg - sensor value`.

    func testSwitchingACalibrationOffAndOnRecalculatesTheReadings() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()
        let profile = Sibionics2CalibrationProfile(mode: .xDripPlus)

        let off = Sibionics2CalibrationEditing.setEnabled(
            false, ids: [fixture.second.id], in: context, sensor: fixture.sensor, profile: profile, disabled: []
        )
        let switchedOff = try off.get()
        XCTAssertEqual(switchedOff.disabled, [fixture.second.id])
        XCTAssertEqual(switchedOff.recalculated.count, 2)
        try context.save()
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 110)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 110, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 120, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calibration?.id, fixture.first.id)
        // Switched off, not deleted.
        XCTAssertEqual(try context.fetch(NSFetchRequest<Calibration>(entityName: "Calibration")).count, 2)

        let on = Sibionics2CalibrationEditing.setEnabled(
            true, ids: [fixture.second.id], in: context, sensor: fixture.sensor, profile: profile,
            disabled: switchedOff.disabled
        )
        XCTAssertEqual(try on.get().disabled, [])
        try context.save()
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 130, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 140, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calibration?.id, fixture.second.id)
    }

    func testSwitchingAnUnknownCalibrationChangesNothing() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()

        let result = Sibionics2CalibrationEditing.setEnabled(
            false, ids: ["not stored"], in: context, sensor: fixture.sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: []
        )
        XCTAssertEqual(result.failure, .unavailable)
        XCTAssertFalse(context.hasChanges)
    }

    func testEditingAFingerstickValueRefitsThePointAndTheReadingsSinceThen() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()

        let result = Sibionics2CalibrationEditing.edit(
            ids: [fixture.second.id], fingerstickMgDl: 150, date: nil, in: context, sensor: fixture.sensor,
            profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: []
        )
        XCTAssertEqual(try result.get().count, 2)
        try context.save()

        XCTAssertEqual(fixture.second.bg, 150)
        XCTAssertEqual(fixture.second.slope, 1, accuracy: 1e-9)
        XCTAssertEqual(fixture.second.intercept, 50, accuracy: 1e-9)
        XCTAssertEqual(fixture.first.intercept, 10, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 110)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 150, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 160, accuracy: 1e-9)
    }

    func testMovingAPointToAnotherTimeTakesTheSensorValueMeasuredThen() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()
        let base = fixture.first.timeStamp

        let result = Sibionics2CalibrationEditing.edit(
            ids: [fixture.second.id], fingerstickMgDl: 120, date: base.addingTimeInterval(60), in: context,
            sensor: fixture.sensor, profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: []
        )
        XCTAssertEqual(try result.get().count, 3)
        try context.save()

        XCTAssertEqual(fixture.second.timeStamp, base.addingTimeInterval(60))
        XCTAssertEqual(fixture.second.rawTimeStamp, base.addingTimeInterval(60))
        XCTAssertEqual(fixture.second.estimateRawAtTimeOfCalibration, 100)
        XCTAssertEqual(fixture.second.intercept, 20, accuracy: 1e-9)
        // The reading the fingerstick was paired with keeps that calibration.
        XCTAssertTrue(fixture.afterFirst.calibrationFlag)
        XCTAssertEqual(fixture.afterFirst.calibration?.id, fixture.second.id)
        XCTAssertEqual(fixture.afterFirst.calculatedValue, 120, accuracy: 1e-9)
        XCTAssertEqual(fixture.afterSecond.calculatedValue, 120, accuracy: 1e-9)
        XCTAssertEqual(fixture.lastReading.calculatedValue, 130, accuracy: 1e-9)
    }

    func testMovingAPointToATimeWithoutReadingsIsRefused() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()

        let result = Sibionics2CalibrationEditing.edit(
            ids: [fixture.second.id], fingerstickMgDl: 120, date: fixture.first.timeStamp.addingTimeInterval(-3600),
            in: context, sensor: fixture.sensor, profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: []
        )
        XCTAssertEqual(result.failure, .noReading)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(fixture.second.bg, 130)
    }

    func testCalibrationDataListsThePointsWithTheirErrorsAndTheCurve() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        try context.save()
        let now = fixture.first.timeStamp.addingTimeInterval(7200)
        let profile = Sibionics2CalibrationProfile(mode: .xDripPlus)

        let data = CalibrationData.load(in: context, sensor: fixture.sensor, profile: profile, disabled: [], now: now)
        XCTAssertEqual(data.points.map { $0.id }, [fixture.second.id, fixture.first.id])
        XCTAssertEqual(data.points.map { $0.status }, [.used, .used])
        XCTAssertEqual(data.points.map { $0.sensorMgDl }, [100, 100])
        XCTAssertEqual(data.points.compactMap { $0.modelMgDl }, [130, 130])
        XCTAssertEqual(data.points.compactMap { $0.errorMgDl }, [0, 20])
        XCTAssertEqual(try XCTUnwrap(data.meanErrorMgDl), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(data.maximumErrorMgDl), 20, accuracy: 1e-9)
        XCTAssertEqual(data.curve.count, 41)
        XCTAssertEqual(try XCTUnwrap(data.curve.first).sensorMgDl, 76.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(data.curve.first).mgDl, 106.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(data.curve.last).sensorMgDl, 123.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(data.curve.last).mgDl, 153.4, accuracy: 1e-9)

        // A switched-off point stays in the table, but counts neither in the curve nor in the errors.
        let without = CalibrationData.load(
            in: context, sensor: fixture.sensor, profile: profile, disabled: [fixture.second.id], now: now
        )
        XCTAssertEqual(without.points.map { $0.status }, [.disabled, .used])
        XCTAssertEqual(without.points.compactMap { $0.modelMgDl }, [110, 110])
        XCTAssertEqual(try XCTUnwrap(without.meanErrorMgDl), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(without.maximumErrorMgDl), 0, accuracy: 1e-9)
    }

    func testCalibrationDataMarksPointsOutsideTheHistoryAsOlder() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let fixture = removalFixture(context)
        let base = fixture.first.timeStamp
        let old = calibrationRow(context, sensor: fixture.sensor, at: base.addingTimeInterval(-10 * 86_400),
                                 bg: 90, sensorValue: 100)
        try context.save()
        let now = base.addingTimeInterval(7200)

        let xDrip = CalibrationData.load(in: context, sensor: fixture.sensor,
                                         profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: [], now: now)
        XCTAssertEqual(xDrip.points.map { $0.id }, [fixture.second.id, fixture.first.id, old.id])
        XCTAssertEqual(xDrip.points.map { $0.status }, [.used, .used, .older])
        XCTAssertEqual(try XCTUnwrap(xDrip.meanErrorMgDl), 10, accuracy: 1e-9)

        // JugglucoNG weighs every fingerstick of the sensor's history window.
        let juggluco = CalibrationData.load(in: context, sensor: fixture.sensor,
                                            profile: Sibionics2CalibrationProfile(mode: .jugglucoNG), disabled: [], now: now)
        XCTAssertEqual(juggluco.points.map { $0.status }, [.used, .used, .used])
    }

    func testTheFirstCalibrationPairIsOnePoint() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let at = sensorStartDate.addingTimeInterval(7200)
        let older = calibrationRow(context, sensor: sensor, at: at, bg: 110, sensorValue: 100)
        let newer = calibrationRow(context, sensor: sensor, at: at.addingTimeInterval(300), bg: 110, sensorValue: 100)
        try context.save()

        let data = CalibrationData.load(
            in: context, sensor: sensor, profile: Sibionics2CalibrationProfile(mode: .xDripPlus), disabled: [],
            now: at.addingTimeInterval(3600)
        )
        XCTAssertEqual(data.points.count, 1)
        XCTAssertEqual(data.points.first?.rowIDs, [older.id, newer.id])
        XCTAssertEqual(data.points.first?.id, newer.id)
    }

    func testApplyingCalibrationsFollowsTheLivePipelineRule() throws {
        let context = try inMemoryContext(model: managedObjectModel())
        let sensor = Sensor(startDate: sensorStartDate, nsManagedObjectContext: context)
        let base = sensorStartDate.addingTimeInterval(20 * 86_400)
        let a = calibrationRow(context, sensor: sensor, at: base.addingTimeInterval(-10 * 86_400), bg: 105, sensorValue: 100)
        let b = calibrationRow(context, sensor: sensor, at: base, bg: 110, sensorValue: 100)
        let c = calibrationRow(context, sensor: sensor, at: base.addingTimeInterval(3600), bg: 130, sensorValue: 100)
        let rows = [a, b, c]
        func ids(_ offset: TimeInterval, _ mode: Sibionics2CalibrationMode) -> [String] {
            Sibionics2CalibrationValue.applying(
                rows, at: base.addingTimeInterval(offset), profile: Sibionics2CalibrationProfile(mode: mode)
            ).map { $0.id }
        }

        // xDrip+: the newest fingerstick before the reading, however old.
        XCTAssertEqual(ids(7200, .xDripPlus), [c.id])
        XCTAssertEqual(ids(1800, .xDripPlus), [b.id])
        XCTAssertEqual(ids(-5 * 86_400, .xDripPlus), [a.id])
        XCTAssertEqual(ids(-11 * 86_400, .xDripPlus), [])
        // JugglucoNG: those of the 23 days before the reading, and always the sensor's first one.
        XCTAssertEqual(ids(7200, .jugglucoNG), [a.id, b.id, c.id])
        XCTAssertEqual(ids(20 * 86_400, .jugglucoNG), [a.id, b.id, c.id])
    }

    func testDisabledCalibrationsAreKeptInTheDefaults() throws {
        let name = "CalibrationDisabledStoreTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(CalibrationDisabledStore.ids(defaults: defaults), [])
        CalibrationDisabledStore.save(["b", "a"], defaults: defaults)
        XCTAssertEqual(CalibrationDisabledStore.ids(defaults: defaults), ["a", "b"])
        CalibrationDisabledStore.save([], defaults: defaults)
        XCTAssertNil(defaults.object(forKey: CalibrationDisabledStore.key))
    }

}

private extension Result {
    var failure: Failure? {
        guard case let .failure(error) = self else { return nil }
        return error
    }
}

/// `SibionicsSkinTemperatureStore`. Every expected value comes from a Python port of `merged`
/// (five-minute windows keyed by epoch time, newest sample of a window wins, 48 hours from the
/// newest sample, 10 minutes of clock tolerance).
final class SibionicsSkinTemperatureStoreTests: XCTestCase {
    /// On a five-minute boundary (1_700_000_100 / 300 = 5_666_667) and long past, so the future
    /// tolerance never matters for a store that records with the real clock.
    private let start = Date(timeIntervalSince1970: 1_700_000_100)
    private let minuteTemperatures = [33.0, 33.1, 33.2, 33.3, 33.4, 33.5, 33.6, 33.7, 33.8, 33.9, 34.0, 34.1]

    private func sample(_ offset: TimeInterval, _ celsius: Double) -> SibionicsSkinTemperatureStore.Sample {
        SibionicsSkinTemperatureStore.Sample(date: start.addingTimeInterval(offset), celsius: celsius)
    }

    private func offsets(_ samples: [SibionicsSkinTemperatureStore.Sample]) -> [TimeInterval] {
        samples.map { $0.date.timeIntervalSince(start) }
    }

    func testMinutesKeepOneNewestSamplePerFiveMinutesInTimeOrder() {
        // Minutes 0...11 in a scrambled order: windows 0-4, 5-9 and 10-11 keep minutes 4, 9 and 11.
        let scrambled = [7, 2, 11, 0, 9, 4, 1, 10, 5, 3, 8, 6]
        let incoming = scrambled.map { sample(Double($0) * 60, minuteTemperatures[$0]) }
        let merged = SibionicsSkinTemperatureStore.merged([], adding: incoming, now: start.addingTimeInterval(660))
        XCTAssertEqual(offsets(merged), [240, 540, 660])
        XCTAssertEqual(merged.map(\.celsius), [33.4, 33.9, 34.1])

        // The same minutes arriving live, one by one, end up the same.
        var live: [SibionicsSkinTemperatureStore.Sample] = []
        for minute in 0..<12 {
            let next = sample(Double(minute) * 60, minuteTemperatures[minute])
            live = SibionicsSkinTemperatureStore.merged(live, adding: [next], now: next.date)
        }
        XCTAssertEqual(live, merged)
    }

    func testMergingTheSameMinutesAgainChangesNothing() {
        let incoming = (0..<12).map { sample(Double($0) * 60, minuteTemperatures[$0]) }
        let once = SibionicsSkinTemperatureStore.merged([], adding: incoming, now: start.addingTimeInterval(660))
        let twice = SibionicsSkinTemperatureStore.merged(once, adding: incoming, now: start.addingTimeInterval(660))
        XCTAssertEqual(twice, once)
        XCTAssertEqual(SibionicsSkinTemperatureStore.merged(once, adding: once, now: start.addingTimeInterval(660)), once)
    }

    func testSameMomentIsCountedOnceAndTheLaterSampleWins() {
        let merged = SibionicsSkinTemperatureStore.merged([sample(60, 33.0)], adding: [sample(60, 34.0)],
                                                          now: start.addingTimeInterval(60))
        XCTAssertEqual(merged, [sample(60, 34.0)])
        // An older sample of the same window never replaces a newer one.
        let kept = SibionicsSkinTemperatureStore.merged([sample(200, 35.0)], adding: [sample(100, 31.0)],
                                                        now: start.addingTimeInterval(200))
        XCTAssertEqual(kept, [sample(200, 35.0)])
    }

    func testHistoryIsTrimmedTo48HoursFromTheNewestSample() {
        // 601 samples five minutes apart cover 50 hours; the last 48 hours are 577 of them.
        let series = (0..<601).map { sample(300 * Double($0), 30 + Double($0 % 20) * 0.1) }
        let merged = SibionicsSkinTemperatureStore.merged([], adding: series, now: series[600].date)
        XCTAssertEqual(merged.count, 577)
        XCTAssertEqual(offsets(merged).first, 7200)
        XCTAssertEqual(offsets(merged).last, 180_000)
        XCTAssertEqual(try XCTUnwrap(merged.first).celsius, 30.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(merged.last).celsius, 30.0, accuracy: 1e-9)

        // Older stored samples fall out when a much newer one arrives; exactly 48 hours stays.
        let existing = [sample(0, 33.0), sample(36_000, 33.5)]
        let adding = [sample(216_000, 34.0), sample(216_000 - 172_800, 31.0), sample(216_000 - 172_801 - 300, 30.0)]
        let trimmed = SibionicsSkinTemperatureStore.merged(existing, adding: adding, now: start.addingTimeInterval(216_000))
        XCTAssertEqual(offsets(trimmed), [43_200, 216_000])
        XCTAssertEqual(trimmed.map(\.celsius), [31.0, 34.0])
    }

    func testSamplesAheadOfTheClockOrImplausibleAreDropped() {
        let now = start
        let future = SibionicsSkinTemperatureStore.merged([], adding: [sample(600, 33.0), sample(601, 34.0)], now: now)
        XCTAssertEqual(future, [sample(600, 33.0)])

        let incoming = [sample(0, 0), sample(300, 80), sample(600, .nan), sample(900, -1), sample(1200, 79.9),
                        sample(1500, 0.1), sample(1800, .infinity)]
        let kept = SibionicsSkinTemperatureStore.merged([], adding: incoming, now: start.addingTimeInterval(1800))
        XCTAssertEqual(kept, [sample(1200, 79.9), sample(1500, 0.1)])
    }

    func testSummaryAndMostRecentSeries() throws {
        let series = [sample(240, 33.4), sample(540, 33.9), sample(660, 34.1)]
        let summary = try XCTUnwrap(SibionicsSkinTemperatureStore.summary(of: series))
        XCTAssertEqual(summary.minimum, 33.4)
        XCTAssertEqual(summary.maximum, 34.1)
        XCTAssertEqual(summary.average, 33.8, accuracy: 1e-9)
        XCTAssertNil(SibionicsSkinTemperatureStore.summary(of: []))

        let older = [sample(0, 33.0), sample(300, 33.1)]
        let newer = [sample(600, 34.0)]
        let ancient = [sample(-3 * 86_400, 30.0)]
        let now = start.addingTimeInterval(900)
        XCTAssertEqual(SibionicsSkinTemperatureStore.mostRecent([older, newer, ancient], now: now), newer)
        XCTAssertEqual(SibionicsSkinTemperatureStore.mostRecent([ancient], now: now), [])
        XCTAssertEqual(SibionicsSkinTemperatureStore.mostRecent([], now: now), [])
        // The newest report counts while it is at most 48 hours old.
        XCTAssertEqual(SibionicsSkinTemperatureStore.mostRecent([older, newer], now: start.addingTimeInterval(600 + 172_800)), newer)
        XCTAssertEqual(SibionicsSkinTemperatureStore.mostRecent([older, newer], now: start.addingTimeInterval(601 + 172_800)), [])
    }

    func testReadingBecomesASampleRoundedToTenthsAndAJournalReplayReadsBackTheSame() throws {
        func reading(_ celsius: Double) -> Sibionics2RawReading {
            Sibionics2RawReading(index: 5, eventTime: start, temperatureC: celsius, impedance: 0, rawMmol: 6,
                                 trend: .notDetermined, reindex: 0)
        }
        XCTAssertEqual(SibionicsSkinTemperatureStore.sample(from: reading(33.29999923706055)), sample(0, 33.3))
        XCTAssertEqual(SibionicsSkinTemperatureStore.sample(from: reading(36.04)), sample(0, 36.0))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(from: reading(0)))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(from: reading(80)))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(from: reading(.nan)))

        // The journal keeps the temperature as a Float; the replayed minute is the same sample.
        for celsius in [29.3, 31.7, 33.3, 36.0] {
            let original = reading(celsius)
            let journaled = SibionicsSourceJournal.reading(from: SibionicsSourceJournal.sample(from: original, variant: .sibionics2))
            XCTAssertEqual(SibionicsSkinTemperatureStore.sample(from: journaled), SibionicsSkinTemperatureStore.sample(from: original))
        }
    }

    func testATemperatureFromAnotherSensorBecomesASampleRoundedToTenths() {
        // AiDex, iCan and Anytime report Float values with 0.01 or 0.1 °C steps; both are kept at 0.1.
        XCTAssertEqual(SibionicsSkinTemperatureStore.sample(date: start, celsius: Double(Float(3329) / 100)), sample(0, 33.3))
        XCTAssertEqual(SibionicsSkinTemperatureStore.sample(date: start, celsius: Double(Float(3345) / 100)), sample(0, 33.5))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(date: start, celsius: 0))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(date: start, celsius: -5))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(date: start, celsius: 80))
        XCTAssertNil(SibionicsSkinTemperatureStore.sample(date: start, celsius: .nan))
    }

    func testTextShowsOneDecimalInCelsius() {
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(SibionicsSkinTemperatureStore.text(33.3, locale: english), "33.3 °C")
        XCTAssertEqual(SibionicsSkinTemperatureStore.text(36, locale: english), "36.0 °C")
    }

    func testStoreKeepsEachSensorInItsOwnFileAndClearForgetsIt() throws {
        let address = "temperature-test-\(UUID().uuidString)"
        let other = "temperature-test-\(UUID().uuidString)"
        defer {
            SibionicsSkinTemperatureStore.clear(for: address)
            SibionicsSkinTemperatureStore.clear(for: other)
        }
        let incoming = (0..<12).map { sample(Double($0) * 60, minuteTemperatures[$0]) }
        SibionicsSkinTemperatureStore.record(incoming, for: address, now: start.addingTimeInterval(660))
        let expected = [sample(240, 33.4), sample(540, 33.9), sample(660, 34.1)]
        XCTAssertEqual(SibionicsSkinTemperatureStore.samples(for: address), expected)
        XCTAssertEqual(SibionicsSkinTemperatureStore.latest(for: address), expected.last)
        XCTAssertTrue(SibionicsSkinTemperatureStore.samples(for: other).isEmpty)

        // The file holds the same list (recording is asynchronous; reading above waited for it).
        let directory = try XCTUnwrap(SibionicsSkinTemperatureStore.directoryURL)
        let file = directory.appendingPathComponent(SibionicsSkinTemperatureStore.fileKey(for: address) + ".json")
        let stored = try JSONDecoder().decode([SibionicsSkinTemperatureStore.Sample].self, from: Data(contentsOf: file))
        XCTAssertEqual(stored, expected)

        SibionicsSkinTemperatureStore.clear(for: address)
        XCTAssertTrue(SibionicsSkinTemperatureStore.samples(for: address).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testBatchProcessorRecordsTemperatureOnceAcrossLiveHistoryAndJournalReplay() throws {
        let address = "temperature-test-\(UUID().uuidString)"
        let suite = "SibionicsSkinTemperatureStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            SibionicsSkinTemperatureStore.clear(for: address)
        }
        let stateStore = Sibionics2ReadingStateStore(userDefaults: defaults)
        func makeProcessor() -> Sibionics2ReadingBatchProcessor {
            Sibionics2ReadingBatchProcessor(deviceIdentifier: address, stateStore: stateStore,
                processor: Sibionics2GlucoseProcessor(sensitivity: 1.0, stockFamily: .v115g))
        }
        func minute(_ index: Int, temperature: Double) -> Sibionics2RawReading {
            Sibionics2RawReading(index: index, eventTime: start.addingTimeInterval(Double(index - 1) * 60),
                                 temperatureC: temperature, impedance: 0, rawMmol: 6, trend: .notDetermined, reindex: 0)
        }
        let readings = (1...12).map { minute($0, temperature: minuteTemperatures[$0 - 1]) }
        let expected = [sample(240, 33.4), sample(540, 33.9), sample(660, 34.1)]

        var processor = makeProcessor()
        _ = processor.process(readings, receivedAt: readings[11].eventTime)
        XCTAssertEqual(SibionicsSkinTemperatureStore.samples(for: address), expected)
        // The same minutes again, as when the sensor repeats a page.
        _ = processor.process(readings, receivedAt: readings[11].eventTime)
        XCTAssertEqual(SibionicsSkinTemperatureStore.samples(for: address), expected)
        // A replay from the source journal starts a processor from scratch over the same minutes.
        stateStore.clear(for: address)
        var replaying = makeProcessor()
        _ = replaying.process(readings, receivedAt: readings[11].eventTime)
        XCTAssertEqual(SibionicsSkinTemperatureStore.samples(for: address), expected)
        // A minute without a temperature adds nothing.
        _ = replaying.process([minute(13, temperature: 0)], receivedAt: readings[11].eventTime.addingTimeInterval(60))
        XCTAssertEqual(SibionicsSkinTemperatureStore.samples(for: address), expected)
    }
}
