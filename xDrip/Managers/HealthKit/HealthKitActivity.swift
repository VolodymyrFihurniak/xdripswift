//
//  HealthKitActivity.swift
//  xdrip
//
//  Apple Health activity. Finished workouts become Exercise treatments (with an intensity), steps
//  and heart rate are drawn on the Home chart, and the newest weigh-in becomes the body weight of the
//  insulin curves. Counterpart of JugglucoNG's Health Connect journal activity sync and, for the
//  weight, Glucy's (`HealthConnectActivityImporter`). Read only: nothing is written to Apple Health,
//  and the glucose export in `HealthKitManager` is untouched.
//
//  Never compiled outside the CI, never tried on a phone or with an Apple Watch.
//

import CoreData
import Foundation
import HealthKit
import os
import UIKit

// MARK: - Settings

enum HealthActivityKey {
    static let workouts = "healthActivityWorkoutsEnabled"
    static let steps = "healthActivityShowSteps"
    static let heartRate = "healthActivityShowHeartRate"
    /// Workouts already decided on: Apple Health id -> start time (seconds since 1970).
    static let ledger = "healthActivityImportedWorkouts"
    static let lastSync = "healthActivityLastSync"
    static let importedCount = "healthActivityImportedCount"
    static let lastProblem = "healthActivityLastProblem"
    /// The body weight switch, and the weigh-in it applied last: its date and weight.
    static let weight = "healthActivityWeightEnabled"
    static let weightSampleDate = "healthActivityWeightSampleDate"
    static let weightSampleKg = "healthActivityWeightSampleKg"
}

extension UserDefaults {
    /// Settings > Experimental features > Treatments and devices > Apple Health activity. Off by default.
    var healthActivityWorkoutsEnabled: Bool {
        get { bool(forKey: HealthActivityKey.workouts) }
        set { set(newValue, forKey: HealthActivityKey.workouts) }
    }

    var healthActivityShowsSteps: Bool {
        get { bool(forKey: HealthActivityKey.steps) }
        set { set(newValue, forKey: HealthActivityKey.steps) }
    }

    var healthActivityShowsHeartRate: Bool {
        get { bool(forKey: HealthActivityKey.heartRate) }
        set { set(newValue, forKey: HealthActivityKey.heartRate) }
    }

    /// Settings > Experimental features > Glucose prediction > Weight from Apple Health. Off by default.
    var healthActivityWeightEnabled: Bool {
        get { bool(forKey: HealthActivityKey.weight) }
        set { set(newValue, forKey: HealthActivityKey.weight) }
    }
}

extension Notification.Name {
    /// Posted by the settings screen: read the workouts now, whatever the last attempt was.
    static let healthActivityImportRequested = Notification.Name("healthActivityImportRequested")
}

// MARK: - Workouts (pure rules)

/// A finished workout, reduced to what the importer needs.
struct HealthWorkoutSample: Equatable {
    /// The workout's Apple Health UUID.
    let id: String
    let start: Date
    let end: Date
    /// Average METs from the workout's metadata (a workout recorded by an Apple Watch carries it).
    let averageMETs: Double?
    /// What the activity type alone suggests; used when there are no METs.
    let typeIntensity: ExperimentalExerciseIntensity

    var durationMinutes: Double { HealthActivityRules.durationMinutes(start: start, end: end) }
    var intensity: ExperimentalExerciseIntensity {
        HealthActivityRules.intensity(averageMETs: averageMETs, typeIntensity: typeIntensity)
    }
}

/// An exercise treatment that is already logged: when it starts and how long it lasts.
struct HealthExistingExercise: Equatable {
    let start: Date
    let minutes: Double
}

/// What one import pass decided.
struct HealthWorkoutPlan: Equatable {
    var toAdd: [HealthWorkoutSample] = []
    var alreadyImported = 0
    var coveredByEntry = 0
    var skipped = 0
    /// Every new workout the pass has decided on, with its start. It is remembered, so an entry the person
    /// deleted or edited is never brought back or overwritten (JugglucoNG keeps edited journal rows the same way).
    var ledgerAdditions: [String: Date] = [:]
}

enum HealthActivityRules {
    /// `enteredBy` of imported workouts, so they are never taken for hand-written ones.
    static let enteredBy = "Apple Health"
    /// JugglucoNG reads the last 14 days.
    static let windowSeconds: TimeInterval = 14 * 24 * 60 * 60
    static let ledgerRetentionSeconds: TimeInterval = 15 * 24 * 60 * 60
    /// A workout that an existing exercise entry overlaps by this long (or by half of it, when shorter) is that entry.
    static let coverageSeconds: TimeInterval = 120
    /// A start this far past now is a clock error, not a workout.
    static let futureToleranceSeconds: TimeInterval = 5 * 60
    static let minimumSyncInterval: TimeInterval = 5 * 60
    /// Compendium of Physical Activities: light below 3 METs, vigorous from 6.
    static let lightMETsLimit = 3.0
    static let intenseMETsLimit = 6.0

    /// Whole minutes between start and end, at least one: the treatment's value.
    static func durationMinutes(start: Date, end: Date) -> Double {
        max((end.timeIntervalSince(start) / 60).rounded(), 1)
    }

    /// The workout's own METs decide; without them the activity type's usual effort.
    static func intensity(averageMETs: Double?, typeIntensity: ExperimentalExerciseIntensity) -> ExperimentalExerciseIntensity {
        guard let mets = averageMETs, mets.isFinite, mets > 0 else { return typeIntensity }
        if mets < lightMETsLimit { return .light }
        return mets < intenseMETsLimit ? .moderate : .intense
    }

    /// The notes token the forecast and the treatment editor read.
    static func notes(for intensity: ExperimentalExerciseIntensity) -> String {
        "intensity:" + intensity.rawValue
    }

    static func covers(_ entry: HealthExistingExercise, _ workout: HealthWorkoutSample) -> Bool {
        let minutes = entry.minutes.isFinite ? min(max(entry.minutes, 0), 24 * 60) : 0
        let entryEnd = entry.start.addingTimeInterval(minutes * 60)
        let overlap = min(entryEnd, workout.end).timeIntervalSince(max(entry.start, workout.start))
        let needed = min(coverageSeconds, workout.end.timeIntervalSince(workout.start) / 2)
        return overlap >= needed
    }
}

enum HealthWorkoutPlanner {
    /// Decides which of `workouts` become treatments. A workout is left out when it was decided on before
    /// (`imported`), starts outside the 14-day window, or an exercise entry already covers its time: a hand-written
    /// one, an earlier import, or another workout of this pass (an iPhone and an Apple Watch record the same session).
    static func plan(workouts: [HealthWorkoutSample], imported: Set<String>, existing: [HealthExistingExercise],
                     now: Date) -> HealthWorkoutPlan {
        var plan = HealthWorkoutPlan()
        var covering = existing
        let windowStart = now.addingTimeInterval(-HealthActivityRules.windowSeconds)
        let latestStart = now.addingTimeInterval(HealthActivityRules.futureToleranceSeconds)
        let ordered = workouts.sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
        for workout in ordered {
            guard workout.end > workout.start, workout.start >= windowStart, workout.start <= latestStart else {
                plan.skipped += 1
                continue
            }
            if imported.contains(workout.id) {
                plan.alreadyImported += 1
                continue
            }
            plan.ledgerAdditions[workout.id] = workout.start
            if covering.contains(where: { HealthActivityRules.covers($0, workout) }) {
                plan.coveredByEntry += 1
                continue
            }
            plan.toAdd.append(workout)
            covering.append(HealthExistingExercise(start: workout.start, minutes: workout.durationMinutes))
        }
        return plan
    }
}

enum HealthActivityLedger {
    static func load(defaults: UserDefaults = .standard) -> [String: Date] {
        guard let stored = defaults.dictionary(forKey: HealthActivityKey.ledger) as? [String: Double] else { return [:] }
        return stored.mapValues { Date(timeIntervalSince1970: $0) }
    }

    static func save(_ ledger: [String: Date], defaults: UserDefaults = .standard) {
        defaults.set(ledger.mapValues { $0.timeIntervalSince1970 }, forKey: HealthActivityKey.ledger)
    }

    /// `ledger` plus `additions`, without the workouts that have left the window for good.
    static func merged(_ ledger: [String: Date], adding additions: [String: Date], now: Date) -> [String: Date] {
        let cutoff = now.addingTimeInterval(-HealthActivityRules.ledgerRetentionSeconds)
        return ledger.merging(additions) { _, new in new }.filter { $0.value >= cutoff }
    }
}

// MARK: - Body weight

/// The newest weigh-in in Apple Health replaces the body weight of the insulin curves, as Glucy's
/// `HealthConnectActivityImporter.syncLatestWeight` does with Health Connect. A weigh-in is applied
/// once, so a weight typed afterwards stays until the next, newer weigh-in.
enum HealthWeightImport {
    /// Glucy `WEIGHT_IMPORT_MAX_AGE_DAYS`: an older weigh-in does not replace what is entered.
    static let maximumAgeSeconds: TimeInterval = 30 * 24 * 60 * 60

    /// The weight to store, or nil when `kg` is implausible, older than 30 days or not newer than
    /// the weigh-in applied last.
    static func weightToApply(kg: Double, date: Date, lastApplied: Date?, now: Date) -> Double? {
        guard kg.isFinite, ExperimentalPredictionModel.bodyWeightRange.contains(kg),
              date > (lastApplied ?? .distantPast),
              date >= now.addingTimeInterval(-maximumAgeSeconds) else { return nil }
        return kg
    }

    /// Stores the weigh-in as the body weight when `weightToApply` allows it, and remembers it.
    @discardableResult
    static func apply(kg: Double, date: Date, defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let lastApplied = defaults.object(forKey: HealthActivityKey.weightSampleDate) as? Date
        guard let weight = weightToApply(kg: kg, date: date, lastApplied: lastApplied, now: now) else { return false }
        defaults.experimentalBodyWeightKg = weight
        defaults.set(date, forKey: HealthActivityKey.weightSampleDate)
        defaults.set(weight, forKey: HealthActivityKey.weightSampleKg)
        return true
    }

    /// Whether the stored body weight is the one Apple Health gave.
    static func storedWeightIsFromHealth(defaults: UserDefaults = .standard) -> Bool {
        guard let stored = defaults.experimentalBodyWeightKg,
              let imported = (defaults.object(forKey: HealthActivityKey.weightSampleKg) as? NSNumber)?.doubleValue else { return false }
        return stored == imported
    }
}

/// Why the last import failed; the settings screen names it.
enum HealthActivityProblem: String {
    case read
    case save

    var title: String {
        switch self {
        case .read: return ExperimentalTexts.text("healthActivity.problemRead", "Apple Health could not be read. It cannot be read while the phone is locked.")
        case .save: return ExperimentalTexts.text("healthActivity.problemSave", "The workouts could not be saved.")
        }
    }
}

// MARK: - Core Data

enum HealthWorkoutImport {
    /// The exercise treatments from `start` on that are not deleted, as plain values.
    static func existingExercise(since start: Date, coreDataManager: CoreDataManager) -> [HealthExistingExercise] {
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND (treatmentdeleted == NO OR treatmentdeleted == nil) AND treatmentType IN %@",
            start as NSDate, [TreatmentType.Exercise.rawValue])
        let entries = (try? coreDataManager.mainManagedObjectContext.fetch(request)) ?? []
        return entries.map { HealthExistingExercise(start: $0.date, minutes: $0.value) }
    }

    /// Writes the planned workouts as Exercise treatments, remembers every decision of the pass and asks for a
    /// Nightscout sync. Writes nothing and returns false when saving fails (the next pass tries again).
    @discardableResult
    static func write(_ plan: HealthWorkoutPlan, coreDataManager: CoreDataManager,
                      defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let context = coreDataManager.mainManagedObjectContext
        var created: [TreatmentEntry] = []
        for workout in plan.toAdd {
            created.append(TreatmentEntry(date: workout.start, value: workout.durationMinutes, treatmentType: .Exercise,
                                          nightscoutEventType: nil, enteredBy: HealthActivityRules.enteredBy,
                                          notes: HealthActivityRules.notes(for: workout.intensity), nsManagedObjectContext: context))
        }
        guard created.isEmpty || coreDataManager.saveChanges() else {
            // Unsaved entries would be saved by the next unrelated save and then imported a second time.
            for entry in created { context.delete(entry) }
            defaults.set(HealthActivityProblem.save.rawValue, forKey: HealthActivityKey.lastProblem)
            return false
        }
        HealthActivityLedger.save(HealthActivityLedger.merged(HealthActivityLedger.load(defaults: defaults),
                                                              adding: plan.ledgerAdditions, now: now), defaults: defaults)
        defaults.set(defaults.integer(forKey: HealthActivityKey.importedCount) + created.count, forKey: HealthActivityKey.importedCount)
        defaults.set(now, forKey: HealthActivityKey.lastSync)
        defaults.removeObject(forKey: HealthActivityKey.lastProblem)
        if !created.isEmpty {
            defaults.timeStampLatestNightscoutSyncRequest = now
            defaults.nightscoutSyncRequired = true
        }
        return true
    }
}

// MARK: - Apple Health access

enum HealthActivityAccess {
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Everything the activity features read.
    static func readTypes() -> Set<HKObjectType> {
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) { types.insert(steps) }
        if let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) { types.insert(heartRate) }
        return types
    }

    /// Asked for on its own, only when the weight switch is turned on.
    static func weightReadTypes() -> Set<HKObjectType> {
        guard let bodyMass = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return [] }
        return [bodyMass]
    }

    /// Shows Apple Health's permission sheet once; later calls only report. iOS never says whether a read
    /// was allowed, so the answer means "the request went through", not "access granted".
    static func requestReadAccess(_ types: Set<HKObjectType> = HealthActivityAccess.readTypes(), completion: @escaping (Bool) -> Void) {
        guard isAvailable, !types.isEmpty else {
            completion(false)
            return
        }
        HKHealthStore().requestAuthorization(toShare: nil, read: types) { success, _ in
            DispatchQueue.main.async { completion(success) }
        }
    }

    /// The person turned an activity setting on: ask for access, then read.
    static func settingTurnedOn() {
        requestReadAccess { _ in
            NotificationCenter.default.post(name: .healthActivityImportRequested, object: nil)
        }
    }

    /// The person turned the weight switch on: ask for access to the weight, then read.
    static func weightSettingTurnedOn() {
        requestReadAccess(weightReadTypes()) { _ in
            NotificationCenter.default.post(name: .healthActivityImportRequested, object: nil)
        }
    }

    /// What the activity type alone suggests about the effort.
    static func typeIntensity(_ type: HKWorkoutActivityType) -> ExperimentalExerciseIntensity {
        switch type {
        case .yoga, .pilates, .flexibility, .mindAndBody, .taiChi, .cooldown, .walking, .golf, .bowling, .archery,
             .fishing, .preparationAndRecovery:
            return .light
        case .running, .highIntensityIntervalTraining, .swimming, .rowing, .boxing, .kickboxing, .martialArts,
             .jumpRope, .stairClimbing, .soccer, .basketball, .rugby, .hockey, .crossTraining, .mixedCardio:
            return .intense
        default:
            return .moderate
        }
    }

    private static let metsUnit = HKUnit.kilocalorie().unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.hour()))

    static func sample(from workout: HKWorkout) -> HealthWorkoutSample {
        var mets: Double?
        if let quantity = workout.metadata?[HKMetadataKeyAverageMETs] as? HKQuantity, quantity.is(compatibleWith: metsUnit) {
            mets = quantity.doubleValue(for: metsUnit)
        }
        return HealthWorkoutSample(id: workout.uuid.uuidString, start: workout.startDate, end: workout.endDate,
                                   averageMETs: mets, typeIntensity: typeIntensity(workout.workoutActivityType))
    }
}

// MARK: - Importer

/// Reads the finished workouts of the last 14 days and the newest weigh-in when the app becomes active,
/// when a new glucose reading arrives (at most every five minutes) and when a setting asks, turns the new
/// workouts into Exercise treatments and a new weigh-in into the body weight. HealthKit cannot be read
/// while the phone is locked, so a pass then does nothing.
final class HealthKitActivityManager: NSObject {
    private let coreDataManager: CoreDataManager
    private lazy var healthStore = HKHealthStore()
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryHealthKitActivity)
    /// Main thread only.
    private var isReading = false
    private var lastAttempt: Date?
    private var lastWeightAttempt: Date?

    init(coreDataManager: CoreDataManager) {
        self.coreDataManager = coreDataManager
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(syncWhenDue), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(syncWhenDue), name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(syncNow), name: .healthActivityImportRequested, object: nil)
        syncWhenDue()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func syncWhenDue() { sync(force: false) }
    @objc private func syncNow() { sync(force: true) }

    /// Reads what the switches ask for: the workouts and the newest weigh-in.
    func sync(force: Bool, now: Date = Date()) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.sync(force: force, now: now) }
            return
        }
        syncWorkouts(force: force, now: now)
        syncWeight(force: force, now: now)
    }

    /// Reads the workouts and imports the new ones; does nothing while the setting is off.
    private func syncWorkouts(force: Bool, now: Date) {
        // A read that never answered must not block every later pass.
        if isReading, let last = lastAttempt, now.timeIntervalSince(last) > 120 { isReading = false }
        guard UserDefaults.standard.healthActivityWorkoutsEnabled, HealthActivityAccess.isAvailable, !isReading,
              UIApplication.shared.isProtectedDataAvailable else { return }
        if !force, let last = lastAttempt, now.timeIntervalSince(last) < HealthActivityRules.minimumSyncInterval { return }
        lastAttempt = now
        isReading = true
        let windowStart = now.addingTimeInterval(-HealthActivityRules.windowSeconds)
        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: nil, options: .strictStartDate)
        let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { [weak self] _, samples, error in
            let workouts = error == nil ? (samples as? [HKWorkout])?.map { HealthActivityAccess.sample(from: $0) } : nil
            DispatchQueue.main.async { self?.finishReading(workouts, now: now) }
        }
        healthStore.execute(query)
    }

    /// Reads the newest weigh-in; does nothing while the switch is off. A repeated pass is harmless,
    /// `HealthWeightImport` applies a weigh-in only once.
    private func syncWeight(force: Bool, now: Date) {
        guard UserDefaults.standard.healthActivityWeightEnabled, HealthActivityAccess.isAvailable,
              UIApplication.shared.isProtectedDataAvailable,
              let type = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return }
        if !force, let last = lastWeightAttempt, now.timeIntervalSince(last) < HealthActivityRules.minimumSyncInterval { return }
        lastWeightAttempt = now
        // Glucy `TimeRangeFilter.before(now)`: a weigh-in dated ahead is not the newest one.
        let predicate = HKQuery.predicateForSamples(withStart: nil, end: now, options: .strictEndDate)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { [weak self] _, samples, _ in
            guard let sample = samples?.first as? HKQuantitySample else { return }
            let kg = sample.quantity.doubleValue(for: HKUnit.gramUnit(with: .kilo))
            let date = sample.endDate
            DispatchQueue.main.async {
                guard let self, UserDefaults.standard.healthActivityWeightEnabled,
                      HealthWeightImport.apply(kg: kg, date: date, now: now) else { return }
                trace("body weight taken from Apple Health", log: self.log, category: ConstantsLog.categoryHealthKitActivity, type: .info)
            }
        }
        healthStore.execute(query)
    }

    private func finishReading(_ workouts: [HealthWorkoutSample]?, now: Date) {
        isReading = false
        guard UserDefaults.standard.healthActivityWorkoutsEnabled else { return }
        guard let workouts else {
            UserDefaults.standard.set(HealthActivityProblem.read.rawValue, forKey: HealthActivityKey.lastProblem)
            trace("could not read workouts from Apple Health", log: log, category: ConstantsLog.categoryHealthKitActivity, type: .error)
            return
        }
        let existing = HealthWorkoutImport.existingExercise(
            since: now.addingTimeInterval(-HealthActivityRules.windowSeconds - 24 * 60 * 60), coreDataManager: coreDataManager)
        let plan = HealthWorkoutPlanner.plan(workouts: workouts, imported: Set(HealthActivityLedger.load().keys),
                                             existing: existing, now: now)
        guard HealthWorkoutImport.write(plan, coreDataManager: coreDataManager, now: now) else {
            trace("could not save the imported workouts", log: log, category: ConstantsLog.categoryHealthKitActivity, type: .error)
            return
        }
        trace("workouts read %{public}@, imported %{public}@, already imported %{public}@, covered by an entry %{public}@", log: log,
              category: ConstantsLog.categoryHealthKitActivity, type: .info, workouts.count.description, plan.toAdd.count.description,
              plan.alreadyImported.description, plan.coveredByEntry.description)
    }
}

// MARK: - Steps and heart rate for the chart

enum HealthActivitySeries {
    struct Activity {
        var steps: [GlucoseChartExperimentalPlots.StepBucket] = []
        var heartRate: [GlucoseChartExperimentalPlots.HeartRatePoint] = []
    }

    static let allowedBucketMinutes = [5, 10, 15, 20, 30, 60]
    static let targetBucketCount = 150.0
    static let cacheSeconds: TimeInterval = 120
    /// Heart rates outside this are sensor noise, not a heartbeat.
    static let plausibleHeartRate = 20.0...250.0

    /// The smallest bucket that keeps a window at or below about 150 buckets, from a fixed list.
    static func bucketMinutes(forSpan span: TimeInterval) -> Int {
        let wanted = span / 60 / targetBucketCount
        return allowedBucketMinutes.first { Double($0) >= wanted } ?? allowedBucketMinutes[allowedBucketMinutes.count - 1]
    }

    private static let lock = NSLock()
    private static var cache: [String: (loaded: Date, activity: Activity)] = [:]
    private static let store = HKHealthStore()

    /// Steps per bucket and the average heart rate per bucket of `start...end`. Empty when Apple Health is
    /// unavailable or read access was not given (iOS answers a refused read like an empty store).
    static func load(from start: Date, to end: Date, wantsSteps: Bool, wantsHeartRate: Bool, now: Date = Date()) async -> Activity {
        guard HKHealthStore.isHealthDataAvailable(), end > start, wantsSteps || wantsHeartRate else { return Activity() }
        let minutes = bucketMinutes(forSpan: end.timeIntervalSince(start))
        let key = "\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)|\(minutes)|\(wantsSteps)|\(wantsHeartRate)"
        if let cached = cachedActivity(for: key, now: now) { return cached }

        let anchor = Calendar.current.startOfDay(for: now)
        var result = Activity()
        if wantsSteps {
            let statistics = await collect(.stepCount, options: .cumulativeSum, from: start, to: end, minutes: minutes, anchor: anchor)
            result.steps = statistics.compactMap { bucket in
                guard let steps = bucket.sumQuantity()?.doubleValue(for: HKUnit.count()), steps > 0 else { return nil }
                return GlucoseChartExperimentalPlots.StepBucket(start: bucket.startDate, end: bucket.endDate, steps: steps)
            }
        }
        if wantsHeartRate {
            let perMinute = HKUnit.count().unitDivided(by: HKUnit.minute())
            let statistics = await collect(.heartRate, options: .discreteAverage, from: start, to: end, minutes: minutes, anchor: anchor)
            result.heartRate = statistics.compactMap { bucket in
                guard let bpm = bucket.averageQuantity()?.doubleValue(for: perMinute), plausibleHeartRate.contains(bpm) else { return nil }
                let halfWidth = bucket.endDate.timeIntervalSince(bucket.startDate) / 2
                return GlucoseChartExperimentalPlots.HeartRatePoint(date: bucket.startDate.addingTimeInterval(halfWidth), bpm: bpm,
                                                                    halfWidth: halfWidth)
            }
        }
        remember(result, for: key, now: now)
        return result
    }

    private static func cachedActivity(for key: String, now: Date) -> Activity? {
        lock.lock()
        defer { lock.unlock() }
        guard let cached = cache[key], now.timeIntervalSince(cached.loaded) < cacheSeconds else { return nil }
        return cached.activity
    }

    private static func remember(_ activity: Activity, for key: String, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        if cache.count > 6 { cache.removeAll() }
        cache[key] = (now, activity)
    }

    private static func collect(_ identifier: HKQuantityTypeIdentifier, options: HKStatisticsOptions, from start: Date, to end: Date,
                                minutes: Int, anchor: Date) async -> [HKStatistics] {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate, options: options,
                                                    anchorDate: anchor, intervalComponents: DateComponents(minute: minutes))
            query.initialResultsHandler = { _, collection, _ in
                let buckets = collection?.statistics() ?? []
                continuation.resume(returning: buckets.filter { $0.endDate > start && $0.startDate < end })
            }
            store.execute(query)
        }
    }
}
