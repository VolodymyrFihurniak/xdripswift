//
//  HealthKitActivityTests.swift
//  xdripTests
//
//  Apple Health activity: workout duration and intensity, the planner that decides which workouts
//  become exercise treatments, the ledger, the write into Core Data, the body weight taken from a
//  weigh-in, the chart helpers for steps and heart rate, blood pressure and its pulse (vectors of
//  Glucy's tests) and the resting heart rate summary. Expected values come from
//  tools/health_activity_reference.py (a Python port of the same rules), not from reading the code.
//  HealthKit itself is never queried here.
//

import CoreData
import HealthKit
import XCTest
@testable import xdrip

final class HealthKitActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func workout(_ id: String, start: TimeInterval, minutes: Double, mets: Double? = nil,
                          type: ExperimentalExerciseIntensity = .moderate) -> HealthWorkoutSample {
        let begin = now.addingTimeInterval(start)
        return HealthWorkoutSample(id: id, start: begin, end: begin.addingTimeInterval(minutes * 60), averageMETs: mets, typeIntensity: type)
    }

    private func workout(_ id: String, start: TimeInterval, seconds: TimeInterval) -> HealthWorkoutSample {
        let begin = now.addingTimeInterval(start)
        return HealthWorkoutSample(id: id, start: begin, end: begin.addingTimeInterval(seconds), averageMETs: nil, typeIntensity: .moderate)
    }

    // MARK: - duration and intensity

    func testDurationIsWholeMinutesWithAtLeastOne() {
        let start = Date(timeIntervalSince1970: 0)
        // tools/health_activity_reference.py: {29: 1, 31: 1, 90: 2, 1900: 32, 3600: 60, 4510: 75}
        let expected: [TimeInterval: Double] = [29: 1, 31: 1, 90: 2, 1900: 32, 3600: 60, 4510: 75]
        for (seconds, minutes) in expected {
            XCTAssertEqual(HealthActivityRules.durationMinutes(start: start, end: start.addingTimeInterval(seconds)), minutes, "\(seconds) s")
        }
    }

    func testIntensityComesFromMETsThenFromTheActivityType() {
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 2.9, typeIntensity: .moderate), .light)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 3.0, typeIntensity: .light), .moderate)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 5.99, typeIntensity: .intense), .moderate)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 6.0, typeIntensity: .light), .intense)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 7.0, typeIntensity: .light), .intense)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 1.5, typeIntensity: .intense), .light)
        // No usable METs: the type's own answer.
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: nil, typeIntensity: .intense), .intense)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: 0, typeIntensity: .light), .light)
        XCTAssertEqual(HealthActivityRules.intensity(averageMETs: .nan, typeIntensity: .moderate), .moderate)
    }

    func testActivityTypesMapToTheirUsualEffort() {
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.running), .intense)
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.highIntensityIntervalTraining), .intense)
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.yoga), .light)
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.walking), .light)
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.cycling), .moderate)
        XCTAssertEqual(HealthActivityAccess.typeIntensity(.other), .moderate)
    }

    func testTheNotesTokenIsTheOneTheForecastAndTheEditorRead() {
        for intensity in ExperimentalExerciseIntensity.allCases {
            let notes = HealthActivityRules.notes(for: intensity)
            XCTAssertEqual(notes, "intensity:" + intensity.rawValue)
            XCTAssertEqual(ExperimentalTreatment(date: now, amount: 30, kind: .exercise, notes: notes).intensity, intensity)
        }
    }

    // MARK: - planner

    func testPlannerImportsEachWorkoutOnce() {
        let a = workout("A", start: -3 * 3600, minutes: 45)
        let b = workout("B", start: -26 * 3600, minutes: 20)
        // tools/health_activity_reference.py: first pass ['B', 'A'] (oldest first), ledger A and B; second pass nothing, 2 already imported.
        let first = HealthWorkoutPlanner.plan(workouts: [a, b], imported: [], existing: [], now: now)
        XCTAssertEqual(first.toAdd.map(\.id), ["B", "A"])
        XCTAssertEqual(Set(first.ledgerAdditions.keys), ["A", "B"])
        XCTAssertEqual(first.ledgerAdditions["A"], a.start)
        XCTAssertEqual(first.toAdd.map(\.durationMinutes), [20, 45])
        let second = HealthWorkoutPlanner.plan(workouts: [a, b], imported: ["A", "B"], existing: [], now: now)
        XCTAssertTrue(second.toAdd.isEmpty)
        XCTAssertEqual(second.alreadyImported, 2)
        XCTAssertTrue(second.ledgerAdditions.isEmpty)
    }

    func testAnExerciseEntryThatCoversAWorkoutKeepsItOut() {
        let a = workout("A", start: -3 * 3600, minutes: 45)
        // A hand-written 30-minute entry starting two minutes after the workout: ['A'] covered, still remembered.
        let plan = HealthWorkoutPlanner.plan(workouts: [a], imported: [], existing: [HealthExistingExercise(start: a.start.addingTimeInterval(120), minutes: 30)], now: now)
        XCTAssertTrue(plan.toAdd.isEmpty)
        XCTAssertEqual(plan.coveredByEntry, 1)
        XCTAssertEqual(Set(plan.ledgerAdditions.keys), ["A"])
    }

    func testBackToBackWorkoutsAreNotMistakenForOne() {
        let first = now.addingTimeInterval(-5 * 3600)
        // The first entry lasts 31 minutes (30 min 40 s, rounded up) and the next workout starts 20 s before it ends:
        // 20 s of overlap against the 120 s needed, so it is imported.
        let next = workout("C", start: -5 * 3600 + 1840, minutes: 20)
        let plan = HealthWorkoutPlanner.plan(workouts: [next], imported: [], existing: [HealthExistingExercise(start: first, minutes: 31)], now: now)
        XCTAssertEqual(plan.toAdd.map(\.id), ["C"])
        XCTAssertEqual(plan.coveredByEntry, 0)
    }

    func testAVeryShortWorkoutNeedsOnlyHalfItsLengthOfOverlap() {
        // A 60-second workout, an entry that overlaps it for 40 s: half of 60 s is 30 s, so it is covered.
        let short = workout("D", start: -3 * 3600, seconds: 60)
        let entry = HealthExistingExercise(start: short.start.addingTimeInterval(-20), minutes: 1)
        let plan = HealthWorkoutPlanner.plan(workouts: [short], imported: [], existing: [entry], now: now)
        XCTAssertTrue(plan.toAdd.isEmpty)
        XCTAssertEqual(plan.coveredByEntry, 1)
    }

    func testAPhoneAndAWatchRecordingOneSessionImportOnlyTheEarlier() {
        let phone = workout("P", start: -4 * 3600, minutes: 30)
        let watch = workout("W", start: -4 * 3600 + 60, minutes: 28)
        // ['P'] imported, 1 covered, both remembered.
        let plan = HealthWorkoutPlanner.plan(workouts: [watch, phone], imported: [], existing: [], now: now)
        XCTAssertEqual(plan.toAdd.map(\.id), ["P"])
        XCTAssertEqual(plan.coveredByEntry, 1)
        XCTAssertEqual(Set(plan.ledgerAdditions.keys), ["P", "W"])
    }

    func testWorkoutsOutsideTheWindowAndBrokenOnesAreSkipped() {
        let day: TimeInterval = 24 * 60 * 60
        let old = workout("OLD", start: -15 * day, minutes: 30)
        let edge = workout("EDGE", start: -14 * day, minutes: 30)
        let flat = workout("FLAT", start: -3600, seconds: 0)
        let future = workout("FUT", start: 600, minutes: 30)
        let soon = workout("SOON", start: 240, minutes: 26)
        // ['EDGE', 'SOON'] imported, 3 skipped: the window starts exactly 14 days back, a start 4 minutes ahead is a clock slip.
        let plan = HealthWorkoutPlanner.plan(workouts: [old, edge, flat, future, soon], imported: [], existing: [], now: now)
        XCTAssertEqual(plan.toAdd.map(\.id), ["EDGE", "SOON"])
        XCTAssertEqual(plan.skipped, 3)
    }

    func testTheLedgerForgetsWorkoutsOlderThanItsRetention() {
        let day: TimeInterval = 24 * 60 * 60
        let ledger = ["old": now.addingTimeInterval(-16 * day), "recent": now.addingTimeInterval(-day), "edgeKeep": now.addingTimeInterval(-15 * day)]
        let merged = HealthActivityLedger.merged(ledger, adding: ["new": now], now: now)
        // ['edgeKeep', 'new', 'recent']
        XCTAssertEqual(Set(merged.keys), ["edgeKeep", "new", "recent"])
    }

    func testTheLedgerSurvivesTheRoundTripThroughUserDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthActivityLedgerTests"))
        defaults.removePersistentDomain(forName: "HealthActivityLedgerTests")
        XCTAssertTrue(HealthActivityLedger.load(defaults: defaults).isEmpty)
        HealthActivityLedger.save(["A": now, "B": now.addingTimeInterval(-60)], defaults: defaults)
        let loaded = HealthActivityLedger.load(defaults: defaults)
        XCTAssertEqual(loaded["A"], now)
        XCTAssertEqual(loaded["B"], now.addingTimeInterval(-60))
        defaults.removePersistentDomain(forName: "HealthActivityLedgerTests")
    }

    // MARK: - Core Data

    func testWritingCreatesExerciseTreatmentsAndRemembersThem() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthActivityImportTests"))
        defaults.removePersistentDomain(forName: "HealthActivityImportTests")
        defer { defaults.removePersistentDomain(forName: "HealthActivityImportTests") }
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let run = workout("A", start: -3 * 3600, minutes: 45, mets: 9.5, type: .moderate)
        let yoga = workout("B", start: -26 * 3600, minutes: 20, type: .light)

        let plan = HealthWorkoutPlanner.plan(workouts: [run, yoga], imported: [], existing: [], now: now)
        XCTAssertTrue(HealthWorkoutImport.write(plan, coreDataManager: coreDataManager, defaults: defaults, now: now))

        let stored = try coreDataManager.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest())
            .sorted { $0.date < $1.date }
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(stored.map(\.treatmentType), [.Exercise, .Exercise])
        XCTAssertEqual(stored.map(\.enteredBy), ["Apple Health", "Apple Health"])
        XCTAssertEqual(stored.map(\.value), [20, 45])
        // 9.5 METs is vigorous whatever the type says; the yoga class has no METs and falls back to its type.
        XCTAssertEqual(stored.map(\.notes), ["intensity:light", "intensity:intense"])
        XCTAssertEqual(stored.map(\.date), [yoga.start, run.start])
        XCTAssertEqual(defaults.integer(forKey: HealthActivityKey.importedCount), 2)
        XCTAssertEqual(defaults.object(forKey: HealthActivityKey.lastSync) as? Date, now)
        XCTAssertTrue(defaults.nightscoutSyncRequired)
        XCTAssertNil(defaults.string(forKey: HealthActivityKey.lastProblem))

        // The next pass sees both workouts in the ledger and writes nothing.
        let ledger = HealthActivityLedger.load(defaults: defaults)
        XCTAssertEqual(Set(ledger.keys), ["A", "B"])
        let again = HealthWorkoutPlanner.plan(workouts: [run, yoga], imported: Set(ledger.keys), existing: [], now: now)
        XCTAssertTrue(again.toAdd.isEmpty)
        XCTAssertEqual(again.alreadyImported, 2)

        // A restored backup carries the treatments but not the ledger: the entries themselves keep the workouts from coming twice.
        let existing = HealthWorkoutImport.existingExercise(since: now.addingTimeInterval(-15 * 24 * 60 * 60), coreDataManager: coreDataManager)
        XCTAssertEqual(existing.count, 2)
        let restored = HealthWorkoutPlanner.plan(workouts: [run, yoga], imported: [], existing: existing, now: now)
        XCTAssertTrue(restored.toAdd.isEmpty)
        XCTAssertEqual(restored.coveredByEntry, 2)
    }

    func testADeletedImportedEntryIsNotImportedAgainAndDoesNotCountAsCover() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthActivityDeletedTests"))
        defaults.removePersistentDomain(forName: "HealthActivityDeletedTests")
        defer { defaults.removePersistentDomain(forName: "HealthActivityDeletedTests") }
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let run = workout("A", start: -3 * 3600, minutes: 45)
        let plan = HealthWorkoutPlanner.plan(workouts: [run], imported: [], existing: [], now: now)
        XCTAssertTrue(HealthWorkoutImport.write(plan, coreDataManager: coreDataManager, defaults: defaults, now: now))

        let entry = try XCTUnwrap(coreDataManager.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).first)
        entry.treatmentdeleted = true
        XCTAssertTrue(coreDataManager.saveChanges())

        // The person's deletion is not undone: the ledger still knows the workout.
        let existing = HealthWorkoutImport.existingExercise(since: now.addingTimeInterval(-15 * 24 * 60 * 60), coreDataManager: coreDataManager)
        XCTAssertTrue(existing.isEmpty)
        let again = HealthWorkoutPlanner.plan(workouts: [run], imported: Set(HealthActivityLedger.load(defaults: defaults).keys),
                                              existing: existing, now: now)
        XCTAssertTrue(again.toAdd.isEmpty)
        XCTAssertEqual(again.alreadyImported, 1)
    }

    // MARK: - body weight

    func testAWeighInIsAppliedOnceAndANewerOneReplacesIt() throws {
        // Glucy `latestWeightIsImportedOnceAndNewerWeighInReplacesIt`; tools/health_activity_reference.py:
        // [True, False, False, True, False], the typed 77 kept, 79.5 at the end.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthWeightImportTests"))
        defaults.removePersistentDomain(forName: "HealthWeightImportTests")
        defer { defaults.removePersistentDomain(forName: "HealthWeightImportTests") }
        func apply(_ kg: Double, age: TimeInterval) -> Bool {
            HealthWeightImport.apply(kg: kg, date: now.addingTimeInterval(-age), defaults: defaults, now: now)
        }

        XCTAssertTrue(apply(80, age: 3600))
        XCTAssertEqual(defaults.experimentalBodyWeightKg, 80)
        XCTAssertTrue(HealthWeightImport.storedWeightIsFromHealth(defaults: defaults))
        XCTAssertFalse(apply(80, age: 3600))
        // A weight typed afterwards stays: the same weigh-in does not come back.
        defaults.experimentalBodyWeightKg = 77
        XCTAssertFalse(apply(80, age: 3600))
        XCTAssertEqual(defaults.experimentalBodyWeightKg, 77)
        XCTAssertFalse(HealthWeightImport.storedWeightIsFromHealth(defaults: defaults))
        XCTAssertTrue(apply(79.5, age: 60))
        XCTAssertFalse(apply(5, age: 0))
        XCTAssertEqual(defaults.experimentalBodyWeightKg, 79.5)
    }

    func testAnOldWeighInDoesNotReplaceTheWeight() throws {
        // Glucy `weightImportSkipsStaleRecord`; the reference prints [False, True, False, True], 79.5 at the end.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthWeightStaleTests"))
        defaults.removePersistentDomain(forName: "HealthWeightStaleTests")
        defer { defaults.removePersistentDomain(forName: "HealthWeightStaleTests") }
        let day: TimeInterval = 24 * 60 * 60

        // On first enable a stale weigh-in leaves the weight alone.
        XCTAssertFalse(HealthWeightImport.apply(kg: 80, date: now.addingTimeInterval(-31 * day), defaults: defaults, now: now))
        XCTAssertNil(defaults.experimentalBodyWeightKg)
        let earlier = now.addingTimeInterval(-40 * day)
        XCTAssertTrue(HealthWeightImport.apply(kg: 80, date: earlier, defaults: defaults, now: earlier.addingTimeInterval(3600)))
        // Newer than the applied one, but 31 days old by now.
        XCTAssertFalse(HealthWeightImport.apply(kg: 81, date: now.addingTimeInterval(-31 * day), defaults: defaults, now: now))
        XCTAssertEqual(defaults.experimentalBodyWeightKg, 80)
        XCTAssertTrue(HealthWeightImport.apply(kg: 79.5, date: now.addingTimeInterval(-3600), defaults: defaults, now: now))
        XCTAssertEqual(defaults.experimentalBodyWeightKg, 79.5)
    }

    func testWhichWeighInsAreAccepted() {
        let day: TimeInterval = 24 * 60 * 60
        func weight(_ kg: Double, age: TimeInterval = 0, lastApplied: Date? = nil) -> Double? {
            HealthWeightImport.weightToApply(kg: kg, date: now.addingTimeInterval(-age), lastApplied: lastApplied, now: now)
        }
        // tools/health_activity_reference.py "weight limits": 10 and 400 pass, 30 days old passes, a second more does not.
        XCTAssertEqual(weight(10), 10)
        XCTAssertEqual(weight(400), 400)
        XCTAssertNil(weight(9.9))
        XCTAssertNil(weight(400.1))
        XCTAssertNil(weight(.nan))
        XCTAssertNil(weight(.infinity))
        XCTAssertEqual(weight(70, age: 30 * day), 70)
        XCTAssertNil(weight(70, age: 30 * day + 1))
        XCTAssertNil(weight(70, lastApplied: now))
        XCTAssertNil(weight(70, age: 1, lastApplied: now))
    }

    func testOnlyTheWeightSwitchAsksForTheWeight() throws {
        let bodyMass = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .bodyMass))
        XCTAssertEqual(HealthActivityAccess.weightReadTypes(), [bodyMass])
        XCTAssertFalse(HealthActivityAccess.readTypes().contains(bodyMass))
        // What this phone applied stays here; the switch itself travels in a backup.
        XCTAssertFalse(BackupService.isPortableSetting(HealthActivityKey.weightSampleDate))
        XCTAssertFalse(BackupService.isPortableSetting(HealthActivityKey.weightSampleKg))
        XCTAssertTrue(BackupService.isPortableSetting(HealthActivityKey.weight))
    }

    // MARK: - chart

    func testChartBucketsFollowTheWindowWidth() {
        // tools/health_activity_reference.py: {1: 5, 6: 5, 12: 5, 12.5: 5, 13: 10, 24: 10, 72: 30, 168: 60, 500: 60} (hours -> minutes)
        let expected: [(hours: Double, minutes: Int)] = [(1, 5), (6, 5), (12, 5), (12.5, 5), (13, 10), (24, 10), (72, 30), (168, 60), (500, 60)]
        for (hours, minutes) in expected {
            XCTAssertEqual(HealthActivitySeries.bucketMinutes(forSpan: hours * 3600), minutes, "\(hours) h")
        }
    }

    func testStepsPerMinuteSharesOneScaleAcrossBucketWidths() {
        let start = Date(timeIntervalSince1970: 0)
        typealias Bucket = GlucoseChartExperimentalPlots.StepBucket
        // 30.0, 5.0 (a bucket shorter than a minute counts as one), 18.0
        XCTAssertEqual(Bucket(start: start, end: start.addingTimeInterval(600), steps: 300).perMinute, 30)
        XCTAssertEqual(Bucket(start: start, end: start.addingTimeInterval(30), steps: 5).perMinute, 5)
        XCTAssertEqual(Bucket(start: start, end: start.addingTimeInterval(300), steps: 90).perMinute, 18)
    }

    func testHeartRateRunsBreakAtGapsOfMoreThanThreeBuckets() {
        typealias Point = GlucoseChartExperimentalPlots.HeartRatePoint
        let origin = Date(timeIntervalSince1970: 0)
        func point(_ minute: Double, bpm: Double = 70) -> Point {
            Point(date: origin.addingTimeInterval(minute * 60), bpm: bpm, halfWidth: 150)
        }
        // Minutes 0, 5, 10, 25, 50, 55 in five-minute buckets: a 15-minute gap is joined, a 25-minute gap breaks.
        let runs = GlucoseChartExperimentalPlots.heartRateRuns([55, 0, 25, 5, 50, 10].map { point($0) }, gapBuckets: 3)
        XCTAssertEqual(runs.map { $0.points.map { Int($0.date.timeIntervalSince(origin) / 60) } }, [[0, 5, 10, 25], [50, 55]])
        XCTAssertEqual(runs.map(\.id), [0, 1])
        // A point that is not a number is dropped, and its neighbours (10 minutes apart) stay joined.
        let withNaN = GlucoseChartExperimentalPlots.heartRateRuns([point(0), point(5, bpm: .nan), point(10, bpm: 72)], gapBuckets: 3)
        XCTAssertEqual(withNaN.map { $0.points.map { Int($0.date.timeIntervalSince(origin) / 60) } }, [[0, 10]])
        XCTAssertTrue(GlucoseChartExperimentalPlots.heartRateRuns([], gapBuckets: 3).isEmpty)
    }

    func testActivityLookupsFindTheBucketUnderTheCursor() {
        let origin = Date(timeIntervalSince1970: 1_000_000)
        var plots = GlucoseChartExperimentalPlots()
        XCTAssertFalse(plots.showsActivity)
        plots.steps = [GlucoseChartExperimentalPlots.StepBucket(start: origin, end: origin.addingTimeInterval(600), steps: 300)]
        plots.heartRate = [GlucoseChartExperimentalPlots.HeartRatePoint(date: origin.addingTimeInterval(300), bpm: 88, halfWidth: 300)]
        XCTAssertTrue(plots.showsActivity)
        XCTAssertEqual(plots.stepsPerMinute(at: origin.addingTimeInterval(1)), 30)
        XCTAssertEqual(plots.stepsPerMinute(at: origin), 30)
        // The end of a bucket belongs to the next one.
        XCTAssertNil(plots.stepsPerMinute(at: origin.addingTimeInterval(600)))
        XCTAssertNil(plots.stepsPerMinute(at: origin.addingTimeInterval(-1)))
        XCTAssertEqual(plots.heartRate(at: origin.addingTimeInterval(599)), 88)
        XCTAssertEqual(plots.heartRate(at: origin.addingTimeInterval(600)), 88)
        XCTAssertNil(plots.heartRate(at: origin.addingTimeInterval(601)))
        XCTAssertEqual(plots.stepBuckets(from: origin.addingTimeInterval(599), to: origin.addingTimeInterval(900)).count, 1)
        XCTAssertTrue(plots.stepBuckets(from: origin.addingTimeInterval(600), to: origin.addingTimeInterval(900)).isEmpty)
        XCTAssertEqual(plots.heartRatePoints(from: origin.addingTimeInterval(500), to: origin.addingTimeInterval(900)).count, 1)
        XCTAssertTrue(plots.heartRatePoints(from: origin.addingTimeInterval(601), to: origin.addingTimeInterval(900)).isEmpty)
    }

    // MARK: - blood pressure

    private let cuff = "com.beurer.healthmanagerpro"
    private let otherApp = "com.sec.android.app.shealth"
    private let measured = Date(timeIntervalSince1970: 1_700_000_000)

    private func pressure(_ id: String, at seconds: TimeInterval = 0, source: String? = nil) -> HealthBloodPressureReading {
        HealthBloodPressureReading(id: id, date: measured.addingTimeInterval(seconds), systolic: 128, diastolic: 82,
                                   sourceName: "Cuff", sourceID: source ?? cuff)
    }

    private func pulse(_ id: String, at seconds: TimeInterval, _ bpm: Int, source: String? = nil) -> HealthPulseSample {
        HealthPulseSample(id: id, date: measured.addingTimeInterval(seconds), bpm: bpm, sourceID: source ?? cuff)
    }

    private func pulses(_ readings: [HealthBloodPressureReading], _ samples: [HealthPulseSample]) -> [Int?] {
        HealthBloodPressureRules.pairing(readings, with: samples).map(\.pulse)
    }

    func testBloodPressureIsRoundedAndImplausibleValuesAreDropped() {
        // tools/health_activity_reference.py: Glucy HealthConnectBloodPressureTests and the range edges.
        let expected: [(systolic: Double, diastolic: Double, value: String?)] = [
            (131.6, 84.4, "132/84"), (124.2, 79.8, "124/80"), (129, 82, "129/82"), (100, 100, nil), (80, 120, nil),
            (39.5, 19.5, "40/20"), (39.4, 20, nil), (300.4, 199, "300/199"), (300.5, 199, nil), (200.4, 200.4, nil),
            (.nan, 80, nil), (120, .infinity, nil)
        ]
        for (systolic, diastolic, value) in expected {
            let reading = HealthBloodPressureRules.reading(id: "x", date: measured, systolic: systolic, diastolic: diastolic,
                                                          sourceName: "Cuff", sourceID: cuff)
            XCTAssertEqual(reading?.valueText, value, "\(systolic)/\(diastolic)")
        }
    }

    func testAPulseGoesToTheNearestMeasurementOnlyOnce() {
        // Glucy `oneToOnePairingPrioritizesExactMatchAndNeverDuplicatesOnePulseAcrossTwoMeasurements`.
        let two = [pressure("bp-1"), pressure("bp-2", at: 50)]
        let single = [pulse("rhr-2", at: 50, 72)]
        XCTAssertEqual(pulses(two, single), [nil, 72])
        let both = HealthBloodPressureRules.pairing(two, with: [pulse("rhr-1", at: 0, 66), pulse("rhr-2", at: 50, 72)])
        XCTAssertEqual(both.map(\.pulse), [66, 72])
        // The earlier pulse was deleted in its app: the pairing starts over.
        XCTAssertEqual(pulses(both, single), [nil, 72])
    }

    func testPulsePairingKeepsToTheSourceTheMinuteAndPlausibleValues() {
        // Glucy `pairingRespectsSameOriginWindowPlausibilityAndEmptyInputs`, and the range edges.
        let one = [pressure("bp-1")]
        let candidates = [pulse("rhr-watch", at: 5, 60, source: otherApp), pulse("rhr-far", at: 61, 75),
                          pulse("rhr-near", at: 10, 72), pulse("rhr-mid", at: -25, 70), pulse("rhr-bad", at: 1, 999)]
        XCTAssertEqual(pulses(one, candidates), [72])
        XCTAssertEqual(pulses(one, [pulse("rhr-watch", at: 0, 58, source: otherApp), pulse("rhr-far", at: 61, 72)]), [nil])
        XCTAssertEqual(pulses(one, [pulse("a", at: 60, 70)]), [70])
        XCTAssertEqual(pulses(one, [pulse("a", at: -60.5, 70)]), [nil])
        XCTAssertEqual([25, 250, 24, 251].map { pulses(one, [pulse("a", at: 0, $0)])[0] }, [25, 250, nil, nil])
        XCTAssertEqual(pulses([pressure("bp-1", source: "")], [pulse("a", at: 0, 70, source: "")]), [nil])
        XCTAssertTrue(pulses([], candidates).isEmpty)
    }

    func testBloodPressureMarkersCloseTogetherBecomeTheNewest() {
        typealias Point = GlucoseChartExperimentalPlots.BloodPressurePoint
        let points = [30, 0, 9, 3, 12].map { (minute: Int) -> Point in
            Point(id: String(minute), date: measured.addingTimeInterval(Double(minute) * 60), systolic: 120 + minute, diastolic: 80)
        }
        // tools/health_activity_reference.py: grouping 10 min -> [(9, 9, 3), (12, 12, 1), (30, 30, 1)]
        let grouped = GlucoseChartExperimentalPlots.groupedBloodPressure(points, minimumSeconds: 600)
        XCTAssertEqual(grouped.map(\.id), ["9", "12", "30"])
        XCTAssertEqual(grouped.map(\.count), [3, 1, 1])
        XCTAssertEqual(grouped.map(\.label), ["129/80 ×3", "132/80", "150/80"])
        XCTAssertTrue(GlucoseChartExperimentalPlots.groupedBloodPressure([], minimumSeconds: 600).isEmpty)

        var plots = GlucoseChartExperimentalPlots()
        plots.bloodPressure = points.sorted { $0.date < $1.date }
        XCTAssertEqual(plots.bloodPressurePoints(from: measured.addingTimeInterval(180), to: measured.addingTimeInterval(720)).map(\.id),
                       ["3", "9", "12"])
    }

    func testBloodPressureIsListedBetweenTheTreatmentsByTime() {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: measured.addingTimeInterval(10), value: 4, treatmentType: .Insulin, nightscoutEventType: nil,
                                   enteredBy: nil, notes: nil, nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        let items = TreatmentListItem.merged(treatments: [TreatmentSnapshot(treatmentEntry: entry)],
                                             bloodPressure: [pressure("later", at: 20), pressure("earlier")])
        XCTAssertEqual(items.map(\.date), [measured.addingTimeInterval(20), measured.addingTimeInterval(10), measured])
        XCTAssertEqual(items.map(\.id), [AnyHashable("later"), AnyHashable(entry.objectID), AnyHashable("earlier")])
    }

    func testBloodPressureAndRestingHeartRateAreAskedForByTheirOwnSwitches() throws {
        let systolic = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic))
        let diastolic = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic))
        let heart = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .heartRate))
        let resting = try XCTUnwrap(HKObjectType.quantityType(forIdentifier: .restingHeartRate))
        XCTAssertEqual(HealthActivityAccess.bloodPressureReadTypes(), [systolic, diastolic, heart, resting])
        XCTAssertEqual(HealthActivityAccess.restingHeartRateReadTypes(), [resting])
        XCTAssertFalse(HealthActivityAccess.readTypes().contains(systolic))
        XCTAssertFalse(HealthActivityAccess.readTypes().contains(resting))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HealthActivityPressureTests"))
        defaults.removePersistentDomain(forName: "HealthActivityPressureTests")
        defer { defaults.removePersistentDomain(forName: "HealthActivityPressureTests") }
        XCTAssertFalse(defaults.healthActivityShowsBloodPressure)
        XCTAssertFalse(defaults.healthActivityShowsRestingHeartRate)
        XCTAssertTrue(defaults.healthActivityShowsBloodPressureInList, "the list filter starts on")
        defaults.healthActivityShowsBloodPressureInList = false
        XCTAssertFalse(defaults.healthActivityShowsBloodPressureInList)
    }

    // MARK: - resting heart rate

    private func calendar(_ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func window(endingAt end: TimeInterval, days: Double, _ calendar: Calendar) -> HealthRestingHeartRate.Window? {
        HealthRestingHeartRate.window(periodStart: Date(timeIntervalSince1970: end - days * 86_400),
                                      periodEnd: Date(timeIntervalSince1970: end), calendar: calendar)
    }

    func testRestingHeartRateCoversWholeDaysUpToTheLast() throws {
        // tools/health_activity_reference.py: UTC 7 days (noon, and just after midnight) and Kyiv 14 days over the clock change.
        let utc = try calendar("UTC"), kyiv = try calendar("Europe/Kyiv")
        let cases: [(end: TimeInterval, days: Double, calendar: Calendar, expected: [TimeInterval])] = [
            (1_796_731_200, 7, utc, [1_795_564_800, 1_796_169_600, 1_796_774_400]),
            (1_796_776_200, 7, utc, [1_795_651_200, 1_796_256_000, 1_796_860_800]),
            (1_806_656_400, 14, kyiv, [1_804_284_000, 1_805_493_600, 1_806_699_600])
        ]
        for entry in cases {
            let period = try XCTUnwrap(window(endingAt: entry.end, days: entry.days, entry.calendar))
            XCTAssertEqual([period.previousStart, period.start, period.end].map(\.timeIntervalSince1970), entry.expected)
        }
    }

    func testRestingHeartRateSummarisesThePeriodAndComparesItWithTheOneBefore() throws {
        let utc = try calendar("UTC")
        let period = try XCTUnwrap(window(endingAt: 1_796_776_200, days: 7, utc))
        func rate(_ offset: Int, _ bpm: Double) -> HealthRestingHeartRateDay {
            HealthRestingHeartRateDay(day: period.start.addingTimeInterval(Double(offset) * 86_400), bpm: bpm)
        }
        func summary(_ days: [HealthRestingHeartRateDay]) throws -> HealthRestingHeartRateSummary {
            try XCTUnwrap(HealthRestingHeartRate.summary(of: days, in: period))
        }
        // tools/health_activity_reference.py: 400 and 20 bpm are not a heartbeat, day 7 is after the period.
        let current = [rate(0, 60), rate(1, 58), rate(3, 62), rate(6, 56), rate(2, 400), rate(7, 90)]
        let before = [rate(-7, 64), rate(-4, 62), rate(-1, 63), rate(-8, 20)]
        let full = try summary(current + before)
        XCTAssertEqual(full.days.map(\.bpm), [60, 58, 62, 56])
        XCTAssertEqual(full.average, 59)
        XCTAssertEqual(full.lowest, 56)
        XCTAssertEqual(full.highest, 62)
        XCTAssertEqual(full.previousAverage, 63)
        // Two days before are too few; three against five (60 %) are enough, against six they are not.
        XCTAssertNil(try summary(current + Array(before.prefix(2))).previousAverage)
        XCTAssertEqual(try summary(Array(current.prefix(4)) + [rate(4, 61)] + before).previousAverage, 63)
        XCTAssertNil(try summary((0..<6).map { rate($0, 50 + Double($0)) } + before).previousAverage)
        // Two days now are too few to compare.
        XCTAssertNil(try summary(Array(current.prefix(2)) + before).previousAverage)
        XCTAssertNil(HealthRestingHeartRate.summary(of: before, in: period))
    }
}
