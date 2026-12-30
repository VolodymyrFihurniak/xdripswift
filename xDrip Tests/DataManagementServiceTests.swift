//
//  DataManagementServiceTests.swift
//  xdripTests
//

import Combine
import CoreData
import XCTest
@testable import xdrip

final class DataManagementServiceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @MainActor private func makeStore(linked: Int, unlinked: Int = 0) throws -> CoreDataManager {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                                       persistentStoreURL: directory.appendingPathComponent("history.sqlite"))
        addTeardownBlock {
            try core.disconnectPersistentStoresForTesting()
            try FileManager.default.removeItem(at: directory)
        }

        let context = core.mainManagedObjectContext
        let sensor = Sensor(startDate: start, nsManagedObjectContext: context)
        let calibration = Calibration(timeStamp: start, sensor: sensor, bg: 100, rawValue: 100, adjustedRawValue: 100,
                                      sensorConfidence: 1, rawTimeStamp: start, slope: 1, intercept: 0, distanceFromEstimate: 0,
                                      estimateRawAtTimeOfCalibration: 100, slopeConfidence: 1, deviceName: nil, nsManagedObjectContext: context)
        for index in 0..<(linked + unlinked) {
            let reading = BgReading(timeStamp: start.addingTimeInterval(Double(index) * 60), sensor: sensor,
                                    calibration: index < linked ? calibration : nil, rawData: 100, deviceName: nil,
                                    nsManagedObjectContext: context)
            reading.calibrationFlag = index < linked
        }
        try context.save()
        context.reset()
        let writer = core.privateManagedObjectContext
        try writer.performAndWait {
            try writer.save()
            writer.reset()
        }
        return core
    }

    @MainActor func testDeletingCalibrationKeepsAllLinkedReadingsAndClearsFlags() async throws {
        // More than one enumeration buffer of inverse relationships.
        let core = try makeStore(linked: 288)
        let service = DataManagementService(coreDataManager: core)
        let selection = CleanDataSelection(includesBgReadings: false, includesTreatments: false, includesDeviceStatus: false,
                                           includesCalibrations: true)
        let plan = try await service.deletionPlan(selection: selection, rangeMode: .custom, fromDate: start, throughDate: start)
        let context = core.mainManagedObjectContext
        let retained = try context.fetch(BgReading.fetchRequest())
        XCTAssertTrue(retained.allSatisfy { $0.calibration != nil && $0.calibrationFlag })
        let result = try await service.delete(plan: plan)
        XCTAssertEqual(result.calibrationCount, 1)
        XCTAssertEqual(result.bgReadingCount, 0)
        XCTAssertTrue(retained.allSatisfy { $0.calibration == nil && !$0.calibrationFlag })
        context.reset()
        XCTAssertEqual(try context.count(for: Calibration.fetchRequest()), 0)
        let readings = try context.fetch(BgReading.fetchRequest())
        XCTAssertEqual(readings.count, 288)
        XCTAssertTrue(readings.allSatisfy { $0.calibration == nil && !$0.calibrationFlag })
    }

    @MainActor func testOneLinkedReadingDoesNotLoadUnlinkedHistoryForDeletion() async throws {
        let core = try makeStore(linked: 1, unlinked: 2000)
        let service = DataManagementService(coreDataManager: core)
        let selection = CleanDataSelection(includesBgReadings: true, includesTreatments: false, includesDeviceStatus: false)
        let plan = try await service.deletionPlan(selection: selection, rangeMode: .all, fromDate: nil, throughDate: .now)
        let writer = core.privateManagedObjectContext
        let observer = NotificationCenter.default.publisher(for: .NSManagedObjectContextWillSave, object: writer).sink { _ in
            XCTAssertLessThanOrEqual(writer.deletedObjects.filter { $0 is BgReading }.count, 1)
        }
        defer { observer.cancel() }
        let result = try await service.delete(plan: plan)
        XCTAssertEqual(result.bgReadingCount, 2001)
        XCTAssertEqual(result.calibrationCount, 1)
        XCTAssertEqual(try core.mainManagedObjectContext.count(for: BgReading.fetchRequest()), 0)
        XCTAssertEqual(try core.mainManagedObjectContext.count(for: Calibration.fetchRequest()), 0)
    }

    @MainActor func testDeletingLinkedHistoryInBatchesPreservesCalibrationUsedOutsideRange() async throws {
        let core = try makeStore(linked: 1201)
        let service = DataManagementService(coreDataManager: core)
        let selection = CleanDataSelection(includesBgReadings: true, includesTreatments: false, includesDeviceStatus: false)
        let plan = try await service.deletionPlan(selection: selection, rangeMode: .custom, fromDate: start,
                                                  throughDate: start.addingTimeInterval(1199 * 60))
        let writer = core.privateManagedObjectContext
        let observer = NotificationCenter.default.publisher(for: .NSManagedObjectContextWillSave, object: writer).sink { _ in
            XCTAssertLessThanOrEqual(writer.deletedObjects.filter { $0 is BgReading }.count, 500)
        }
        defer { observer.cancel() }
        let result = try await service.delete(plan: plan)
        XCTAssertEqual(result.bgReadingCount, 1200)
        XCTAssertEqual(result.calibrationCount, 0)
        let readings = try core.mainManagedObjectContext.fetch(BgReading.fetchRequest())
        XCTAssertEqual(readings.count, 1)
        XCTAssertNotNil(readings.first?.calibration)
        XCTAssertEqual(readings.first?.calibrationFlag, true)
    }
}

/// Expected numbers come from `tools/history_import_reference.py`.
final class HistoryImportTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_796_731_200)
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func parse(_ text: String) throws -> HistoryFileContents {
        try HistoryFileParser.parse(Data(text.utf8), timeZone: utc, now: now)
    }

    func testGlucyCsvReadingsAndJournal() throws {
        let csv = """
        Timestamp,Date,Value,RawValue,CalibratedValue,Unit,SensorSerial,RecordType,JournalId,JournalType,JournalTitle,JournalNote,JournalAmount,JournalGlucoseMgDl,JournalDurationMinutes,JournalIntensity,JournalInsulinPresetId,JournalSource,JournalOriginSource,JournalSourceRecordId,JournalCreatedAt,JournalUpdatedAt,PresetId,PresetName,PresetOnsetMinutes,PresetDurationMinutes,PresetAccentColor,PresetCurveJson,PresetBuiltIn,PresetArchived,PresetCountsTowardIob,PresetUseForCalculation,PresetSortOrder
        1796731200000,2026-12-08 12:00:00,5.6,5.4,5.9,mmol/L,S2-ABC,glucose
        1796731260000,2026-12-08 12:01:00,6.1,0,,mmol/L,unknown,glucose
        "1796731300000","2026-12-08 12:01:40","","","","","","journal_entry","1","insulin","Tresiba","","14.0000","","","","7","manual"
        "1796731400000","2026-12-08 12:03:20","","","","","","journal_entry","2","insulin","My basal","","20.0000","","","","8","manual"
        "1796731500000","2026-12-08 12:05:00","","","","","","journal_entry","3","insulin","Fiasp","before, ""lunch"" break","4.5000","","","","9","manual"
        "1796731600000","2026-12-08 12:06:40","","","","","","journal_entry","4","carbs","Carbs","","45.0000","","","","","manual"
        "1796731700000","2026-12-08 12:08:20","","","","","","journal_entry","5","activity","Walk","","","","30","moderate","","manual"
        "1796731800000","2026-12-08 12:10:00","","","","","","journal_entry","6","fingerstick","Glucose","","","118.0000","","","","meter"
        "1796731900000","2026-12-08 12:11:40","","","","","","journal_entry","7","note","Note","line one
        line two","","","","","","manual"
        "1796732000000","2026-12-08 12:13:20","","","","","","journal_entry","8","blood_pressure","Pressure","","","","","","","manual"
        "0","","","","","","","journal_insulin_preset","","","","","","","","","","","","","","7","Tresiba","","","","","","","false"
        "0","","","","","","","journal_insulin_preset","","","","","","","","","","","","","","8","My basal","","","","","","","false"
        "0","","","","","","","journal_insulin_preset","","","","","","","","","","","","","","9","Fiasp","","","","","","","true"
        """
        let contents = try parse(csv)

        XCTAssertEqual(contents.readings, [
            HistoryFileReading(date: base, mgDl: 106.30630630630631, rawMgDl: 97.2972972972973, sensor: "S2-ABC"),
            HistoryFileReading(date: base.addingTimeInterval(60), mgDl: 109.90990990990991, rawMgDl: nil, sensor: "Glucy")
        ])
        XCTAssertEqual(contents.treatments.map(\.kind), [.basalInjection, .basalInjection, .insulin, .carbs, .exercise, .bgCheck, .note])
        XCTAssertEqual(contents.treatments.map(\.value), [14, 20, 4.5, 45, 30, 118, 0])
        XCTAssertEqual(contents.treatments.map(\.notes), [
            "Tresiba", "My basal", "Fiasp before, \"lunch\" break", "Carbs", "Walk intensity:moderate", nil, "line one\nline two"
        ])
        XCTAssertEqual(contents.treatments.first?.source, "Glucy")
        XCTAssertEqual(contents.treatments.first?.date, base.addingTimeInterval(100))
        XCTAssertEqual(contents.unsupportedRows, 1)
        XCTAssertEqual(contents.invalidRows, 0)
    }

    /// Current Glucy writes preset rows one cell short of the header; older exports line up with it.
    func testGlucyPresetRowsInBothLayouts() throws {
        let columns = "Timestamp,Date,Value,RawValue,CalibratedValue,Unit,SensorSerial,RecordType,JournalId,JournalType,JournalTitle,JournalNote,JournalAmount,JournalGlucoseMgDl,JournalDurationMinutes,JournalIntensity,JournalInsulinPresetId,JournalSource,JournalOriginSource,JournalSourceRecordId,JournalCreatedAt,JournalUpdatedAt,PresetId,PresetName,PresetOnsetMinutes,PresetDurationMinutes,PresetAccentColor,PresetCurveJson,PresetBuiltIn,PresetArchived,PresetCountsTowardIob,PresetUseForCalculation,PresetSortOrder"
        func dose(_ offset: Int, preset: Int) -> String {
            "\(1_796_731_200 + offset),,,,,,,journal_entry,\(preset),insulin,Dose,,2.0000,,,,\(preset),manual,,,0,0"
        }
        func preset(_ id: Int, _ name: String, countsTowardIob: Bool, journalCells: Int) -> String {
            let empty = String(repeating: ",", count: journalCells)
            return "0,,,,,,,journal_insulin_preset" + empty + ",\(id),\(name),60,720,0,,false,false,\(countsTowardIob),true,\(id)"
        }
        let contents = try parse([
            columns,
            dose(0, preset: 1),
            dose(100, preset: 2),
            dose(200, preset: 3),
            preset(1, "Night one", countsTowardIob: false, journalCells: 13),
            preset(2, "Night two", countsTowardIob: false, journalCells: 14),
            preset(3, "Meals", countsTowardIob: true, journalCells: 13)
        ].joined(separator: "\n"))

        XCTAssertEqual(contents.treatments.map(\.kind), [.basalInjection, .basalInjection, .insulin])
        XCTAssertEqual(contents.treatments.map(\.notes), ["Night one", "Night two", "Meals"])
        XCTAssertEqual(contents.invalidRows, 0)
    }

    func testJugglucoReadingsTsv() throws {
        let tsv = "Sensorid\tnr\tUnixTime\tYYYY-mm-dd-HH:MM:SS\tTZ\tMin\tmmol/l\tRaw\tdiff\tRate\tChangeLabel\n"
            + "0M0001\t1\t1796731200\t2026-12-08-12:00:00\t0\t100\t6.1\t5.9\t0.2\t0.1\tSTABLE\n"
            + "0M0001\t2\t1796731260\t2026-12-08-12:01:00\t0\t101\t\t\t\t\t\n"
        let contents = try parse(tsv)

        XCTAssertEqual(contents.readings, [
            HistoryFileReading(date: base, mgDl: 109.90990990990991, rawMgDl: 106.30630630630631, sensor: "0M0001")
        ])
        XCTAssertEqual(contents.invalidRows, 1)

        // With its unit setting on "both", Juggluco writes mg/dL under that name.
        let both = try parse("Sensorid\tnr\tUnixTime\tYYYY-mm-dd-HH:MM:SS\tTZ\tMin\tboth\n0M0001\t1\t1796731200\tx\t0\t100\t39\n")
        XCTAssertEqual(both.readings.map(\.mgDl), [39])
    }

    func testJugglucoAmountsAreMappedByLabel() throws {
        let header = "Source\tnr\tUnixTime\tYYYY-mm-dd-HH:MM:SS\tTZ\tValue\tLabel\n"
        let rows = [("4", "Fast Insuli"), ("14", "Long Insuli"), ("30", "Carbohydra"), ("5.8", "Blood"), ("20", "Walk")]
            .enumerated()
            .map { "phone\t\($0.offset)\t\(1_796_731_200 + $0.offset * 100)\tx\t0\t\($0.element.0)\t\($0.element.1)\n" }
            .joined()
        let contents = try parse(header + rows)
        XCTAssertEqual(contents.amounts.count, 5)

        let kinds = Dictionary(uniqueKeysWithValues: contents.amounts.map { ($0.label, HistoryFileParser.suggestedKind(for: $0.label)) })
        XCTAssertEqual(kinds["Fast Insuli"], .insulin)
        XCTAssertEqual(kinds["Long Insuli"], .basalInjection)
        XCTAssertEqual(kinds["Carbohydra"], .carbs)
        XCTAssertEqual(kinds["Blood"], .bgCheck)
        XCTAssertEqual(kinds["Walk"], .note)
        XCTAssertEqual(HistoryFileParser.suggestedKind(for: "Aspart"), .insulin)
        XCTAssertEqual(HistoryFileParser.suggestedKind(for: "Levemir"), .basalInjection)
        XCTAssertEqual(HistoryFileParser.suggestedKind(for: "Dextro"), .carbs)
        XCTAssertEqual(HistoryFileParser.suggestedKind(for: "Breakfast"), .note)

        let converted = HistoryFileParser.treatments(from: contents.amounts, kinds: kinds)
        XCTAssertEqual(converted.invalid, 0)
        XCTAssertEqual(converted.treatments.map(\.value), [4, 14, 30, 104.50450450450451, 0])
        XCTAssertEqual(converted.treatments.map(\.notes), ["Fast Insuli", "Long Insuli", "Carbohydra", nil, "Walk 20"])

        // A label without a chosen meaning is left out.
        XCTAssertEqual(HistoryFileParser.treatments(from: contents.amounts, kinds: ["Blood": .bgCheck]).treatments.count, 1)
    }

    func testUkrainianCsvExportOfThisApp() throws {
        let csv = "\u{FEFF}Дата;Час;Глюкоза (ммоль/л);Зсув від UTC\r\n2026-12-29;07:30:00;6,2;+02:00\r\n"
        let contents = try parse(csv)

        XCTAssertEqual(contents.readings, [
            HistoryFileReading(date: Date(timeIntervalSince1970: 1_798_522_200), mgDl: 111.71171171171171, rawMgDl: nil, sensor: "CSV")
        ])
    }

    func testUnitIsInferredForTheWholeFile() throws {
        let mmol = try parse("Timestamp,Glucose\n1796731200,4.5\n1796731260,6.1\n")
        XCTAssertEqual(mmol.readings.map(\.mgDl), [81.08108108108108, 109.90990990990991])
        let mgDl = try parse("Timestamp,Glucose\n1796731200,39\n1796731260,180\n")
        XCTAssertEqual(mgDl.readings.map(\.mgDl), [39, 180])
    }

    func testFilesWithoutGlucoseColumnsAreRefused() {
        XCTAssertThrowsError(try parse("")) { XCTAssertEqual($0 as? HistoryFileError, .empty) }
        XCTAssertThrowsError(try parse("a,b\n1,2\n")) { XCTAssertEqual($0 as? HistoryFileError, .unknownColumns) }
        // This app's treatments export has a Value and a Unit column too.
        XCTAssertThrowsError(try parse("Date,Time,Type,Value,Unit\n2026-12-29,07:30:00,Carbs,30,g\n")) {
            XCTAssertEqual($0 as? HistoryFileError, .unknownColumns)
        }
    }

    func testDateForms() {
        func seconds(_ text: String) -> TimeInterval? {
            HistoryFileParser.date(text, timeZone: utc)?.timeIntervalSince1970
        }
        XCTAssertEqual(seconds("1796731200"), 1_796_731_200)
        XCTAssertEqual(seconds("1796731200000"), 1_796_731_200)
        XCTAssertEqual(seconds("29.12.2026 07:30"), 1_798_529_400)
        XCTAssertEqual(seconds("2026/12/29 07:30"), 1_798_529_400)
        XCTAssertEqual(seconds("2026-12-29T07:30:15.123Z"), 1_798_529_415)
        XCTAssertEqual(seconds("2026-12-29 07:30 +0200"), 1_798_522_200)
        XCTAssertEqual(seconds("2026-12-29 07:30 -05:30"), 1_798_549_200)
        XCTAssertNil(seconds("01/02/2026 10:00"))
        XCTAssertNil(seconds("2026-13-01 10:00"))
        XCTAssertNil(seconds("2026-12-29"))
    }

    func testPlannerKeepsTheAppsOwnReadings() {
        func reading(_ offset: TimeInterval) -> HistoryFileReading {
            HistoryFileReading(date: base.addingTimeInterval(offset), mgDl: 100, rawMgDl: nil, sensor: "Glucy")
        }
        var existing = HistoryExistingData()
        existing.readingTimes = [600, 900, 2000].map { base.addingTimeInterval($0) }
        existing.coveringTimes = [600, 900].map { base.addingTimeInterval($0) }
        let offsets: [TimeInterval] = [-100, 0, 20, 60, 620, 700, 890, 960, 2010, 2100]

        let plan = HistoryImportPlanner.plan(readings: offsets.map(reading), treatments: [], existing: existing,
                                             cutoff: base.addingTimeInterval(-50))

        XCTAssertEqual(plan.readings.map { $0.date.timeIntervalSince(base) }, [0, 60, 960, 2100])
        XCTAssertEqual(plan.readingsAlreadyThere, 5)
        XCTAssertEqual(plan.tooOld, 1)
    }

    func testPlannerDoesNotDoubleTreatments() {
        func treatment(_ kind: HistoryFileTreatmentKind, _ value: Double, at offset: TimeInterval, notes: String? = nil) -> HistoryFileTreatment {
            HistoryFileTreatment(date: base.addingTimeInterval(offset), kind: kind, value: value, notes: notes, source: "Glucy")
        }
        var existing = HistoryExistingData()
        existing.treatments = [HistoryExistingTreatment(date: base, type: .Insulin, value: 4, notes: nil)]
        let incoming = [
            treatment(.carbs, 30, at: 0),
            treatment(.basalInjection, 4, at: 10),
            treatment(.insulin, 4, at: 30),
            treatment(.insulin, 4.5, at: 30),
            treatment(.note, 0, at: 40, notes: "a"),
            treatment(.note, 0, at: 45, notes: "a"),
            treatment(.insulin, 4, at: 120)
        ]

        let plan = HistoryImportPlanner.plan(readings: [], treatments: incoming, existing: existing, cutoff: .distantPast)

        XCTAssertEqual(plan.treatments, [incoming[0], incoming[3], incoming[4], incoming[6]])
        XCTAssertEqual(plan.treatmentsAlreadyThere, 3)
    }

    @MainActor func testImportAddsOnlyWhatIsNewAndKeepsItOffNightscout() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                                       persistentStoreURL: directory.appendingPathComponent("import.sqlite"))
        addTeardownBlock {
            try core.disconnectPersistentStoresForTesting()
            try FileManager.default.removeItem(at: directory)
        }
        let own = BgReading(timeStamp: base, sensor: nil, calibration: nil, rawData: 100, deviceName: nil,
                            nsManagedObjectContext: core.mainManagedObjectContext)
        own.calculatedValue = 100
        core.saveChangesSynchronously()

        let readings = [10.0, 300.0].map {
            HistoryFileReading(date: base.addingTimeInterval($0), mgDl: 120, rawMgDl: 110, sensor: "S2-ABC")
        }
        let dose = HistoryFileTreatment(date: base, kind: .insulin, value: 4, notes: "Fiasp", source: "Glucy")
        let writer = HistoryImportWriter(coreDataManager: core)

        let first = try await writer.run(readings: readings, treatments: [dose], cutoff: .distantPast) { _ in }
        XCTAssertEqual(first.readingsAdded, 1)
        XCTAssertEqual(first.readingsAlreadyThere, 1)
        XCTAssertEqual(first.treatmentsAdded, 1)

        let stored = try core.mainManagedObjectContext.fetch(BgReading.fetchRequest()).sorted { $0.timeStamp < $1.timeStamp }
        XCTAssertEqual(stored.count, 2)
        let imported = try XCTUnwrap(stored.last)
        XCTAssertTrue(NightscoutImportService.isImportedBgReadingID(imported.id))
        XCTAssertEqual(imported.calculatedValue, 120)
        XCTAssertEqual(imported.rawData, 110)
        XCTAssertEqual(imported.deviceName, "S2-ABC")
        XCTAssertNil(imported.sensor)

        let treatments = try core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest())
        let entry = try XCTUnwrap(treatments.first)
        XCTAssertEqual(treatments.count, 1)
        XCTAssertTrue(entry.uploaded)
        XCTAssertFalse(entry.treatmentdeleted)
        XCTAssertEqual(entry.id, TreatmentEntry.EmptyId)
        XCTAssertEqual(entry.enteredBy, "Glucy")
        XCTAssertEqual(entry.notes, "Fiasp")

        let second = try await writer.run(readings: readings, treatments: [dose], cutoff: .distantPast) { _ in }
        XCTAssertEqual(second.readingsAdded, 0)
        XCTAssertEqual(second.treatmentsAdded, 0)
        XCTAssertEqual(second.readingsAlreadyThere, 2)
        XCTAssertEqual(second.treatmentsAlreadyThere, 1)
    }
}
