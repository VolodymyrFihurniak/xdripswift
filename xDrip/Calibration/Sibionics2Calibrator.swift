import CoreData
import Foundation

/// xDrip+'s existing weighted calibration curve applied to the factory-corrected
/// Sibionics value (mg/dL), which is already the value delivered by the stock core.
///
/// The same curve also serves the other direct sensors whose value is the sensor's own mg/dL result
/// (iCan, AiDex, Anytime, Ottai): a fingerstick moves that value, nothing is written to the sensor.
final class Sibionics2XDripCalibrator: Calibrator {
    let rawValueDivider = 1.0
    let ageAdjustMentNeeded = false
    let sParams = SlopeParameters(
        LOW_SLOPE_1: 1, LOW_SLOPE_2: 1, HIGH_SLOPE_1: 1, HIGH_SLOPE_2: 1,
        DEFAULT_LOW_SLOPE_LOW: 1, DEFAULT_LOW_SLOPE_HIGH: 1, DEFAULT_SLOPE: 1,
        DEFAULT_HIGH_SLOPE_HIGH: 1, DEFAUL_HIGH_SLOPE_LOW: 1
    )

    /// Shown in the trace line "in getCalibrator, calibrator = ...".
    private let name: String

    init(name: String = "Sibionics2XDripCalibrator") {
        self.name = name
    }

    func description() -> String { name }

    func initialCalibration(
        firstCalibrationBgValue: Double, firstCalibrationTimeStamp: Date, secondCalibrationBgValue: Double,
        sensor: Sensor, lastBgReadingsWithCalculatedValue0AndForSensor: inout [BgReading],
        deviceName: String?, nsManagedObjectContext: NSManagedObjectContext
    ) -> (firstCalibration: Calibration?, secondCalibration: Calibration?) {
        // A direct sensor needs no age adjustment, so the sensor-side value is the stored raw value. Readings
        // saved while `NoCalibrator` handled the sensor have a zero here, which would anchor the fit at zero.
        for reading in lastBgReadingsWithCalculatedValue0AndForSensor where reading.rawData > 0 {
            reading.ageAdjustedRawValue = reading.rawData
        }
        let result = Sibionics2WeightedCalibrator().initialCalibration(
            firstCalibrationBgValue: firstCalibrationBgValue,
            firstCalibrationTimeStamp: firstCalibrationTimeStamp,
            secondCalibrationBgValue: secondCalibrationBgValue,
            sensor: sensor,
            lastBgReadingsWithCalculatedValue0AndForSensor: &lastBgReadingsWithCalculatedValue0AndForSensor,
            deviceName: deviceName,
            nsManagedObjectContext: nsManagedObjectContext
        )
        // Both points of the pair carry the same fingerstick, so the fit is an offset. Two consecutive sensor
        // values that are equal (a flat trace) leave the weighted fit without a solution: repair the later one.
        // The readings were adjusted with the first calibration of the pair, which is always a plain offset.
        if let first = result.firstCalibration, let second = result.secondCalibration {
            Self.repairDegenerateFit(of: second, among: [first])
        }
        return result
    }

    func createNewCalibration(
        bgValue: Double, lastBgReading: BgReading?, sensor: Sensor,
        lastCalibrationsForActiveSensorInLastXDays: inout [Calibration], firstCalibration: Calibration,
        deviceName: String?, nsManagedObjectContext: NSManagedObjectContext
    ) -> Calibration? {
        if let lastBgReading, lastBgReading.rawData > 0 {
            lastBgReading.ageAdjustedRawValue = lastBgReading.rawData
        }
        guard let calibration = Sibionics2WeightedCalibrator().createNewCalibration(
            bgValue: bgValue,
            lastBgReading: lastBgReading,
            sensor: sensor,
            lastCalibrationsForActiveSensorInLastXDays: &lastCalibrationsForActiveSensorInLastXDays,
            firstCalibration: firstCalibration,
            deviceName: deviceName,
            nsManagedObjectContext: nsManagedObjectContext
        ) else { return nil }
        if Self.repairDegenerateFit(of: calibration, among: lastCalibrationsForActiveSensorInLastXDays),
           let lastBgReading {
            // The shared implementation already evaluated this reading with the unusable curve.
            let corrected = lastBgReading.ageAdjustedRawValue * calibration.slope + calibration.intercept
            lastBgReading.calculatedValue = min(
                ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue,
                max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, corrected)
            )
            lastBgReading.a = 0
            lastBgReading.b = 0
            lastBgReading.c = lastBgReading.calculatedValue
        }
        return calibration
    }

    /// The weighted fit divides by a spread of the sensor values: with sensor values that are all the same (a flat trace
    /// repeats its value, e.g. 100.9 mg/dL twice) it divides by zero, or returns rounding noise that ignores the fingerstick.
    /// The slope is held at 1 by the slope limits anyway, so the curve is the plain offset `bg - sensor value`.
    /// - returns: true when the curve was replaced
    @discardableResult
    static func repairDegenerateFit(of calibration: Calibration, among others: [Calibration]) -> Bool {
        let values = others.map { $0.estimateRawAtTimeOfCalibration } + [calibration.estimateRawAtTimeOfCalibration]
        let spread = (values.max() ?? 0) - (values.min() ?? 0)
        guard !calibration.slope.isFinite || !calibration.intercept.isFinite || spread < degenerateSpreadMgDl else {
            return false
        }
        calibration.slope = 1
        calibration.intercept = calibration.bg - calibration.estimateRawAtTimeOfCalibration
        return true
    }

    /// Sensor values closer together than this (mg/dL) count as one value when fitting.
    static let degenerateSpreadMgDl = 0.01

    func createNewBgReading(
        rawData: Double, timeStamp: Date?, sensor: Sensor?, last3Readings: inout [BgReading],
        lastCalibrationsForActiveSensorInLastXDays: inout [Calibration],
        firstCalibration: Calibration?, lastCalibration: Calibration?, deviceName: String?,
        nsManagedObjectContext: NSManagedObjectContext
    ) -> BgReading {
        // The stock core has already converted this value to mg/dL. A new sensor
        // must have visible factory readings before the first fingerstick.
        guard firstCalibration != nil, lastCalibration != nil else {
            let reading = NoCalibrator().createNewBgReading(
                rawData: rawData, timeStamp: timeStamp, sensor: sensor,
                last3Readings: &last3Readings,
                lastCalibrationsForActiveSensorInLastXDays: &lastCalibrationsForActiveSensorInLastXDays,
                firstCalibration: nil, lastCalibration: nil, deviceName: deviceName,
                nsManagedObjectContext: nsManagedObjectContext
            )
            reading.ageAdjustedRawValue = rawData
            return reading
        }
        let reading = Sibionics2WeightedCalibrator().createNewBgReading(
            rawData: rawData, timeStamp: timeStamp, sensor: sensor,
            last3Readings: &last3Readings,
            lastCalibrationsForActiveSensorInLastXDays: &lastCalibrationsForActiveSensorInLastXDays,
            firstCalibration: firstCalibration, lastCalibration: lastCalibration,
            deviceName: deviceName, nsManagedObjectContext: nsManagedObjectContext
        )
        // The shared implementation only sets a calibrated value when a prior
        // reading exists. Its empty-history path otherwise changes zero to the
        // generic error value (38), even though this is a valid factory sample.
        if last3Readings.isEmpty,
           reading.calculatedValue == ConstantsCalibrationAlgorithms.bgReadingErrorValue,
           let lastCalibration {
            let corrected = lastCalibration.slope * rawData + lastCalibration.intercept
            let value = corrected.isFinite && corrected > 0 ? corrected : rawData
            reading.calculatedValue = min(
                ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValueLimit,
                max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, value)
            )
            reading.c = reading.calculatedValue
        }
        return reading
    }
}

/// Calls the shared xDrip weighted implementation for readings with calibration.
private struct Sibionics2WeightedCalibrator: Calibrator {
    let rawValueDivider = 1.0
    let ageAdjustMentNeeded = false
    let sParams = Sibionics2XDripCalibrator().sParams
    func description() -> String { "Sibionics2WeightedCalibrator" }
}

/// The stored-reading value for either calibration family, evaluated at the reading's own time.
enum Sibionics2CalibrationValue {
    static func anchor(_ calibration: Calibration) -> Sibionics2CalibrationAnchor {
        Sibionics2CalibrationAnchor(
            sensorMgDl: calibration.estimateRawAtTimeOfCalibration > 0
                ? calibration.estimateRawAtTimeOfCalibration
                : calibration.adjustedRawValue,
            fingerstickMgDl: calibration.bg,
            timeStamp: calibration.timeStamp
        )
    }

    static func calibrated(
        _ raw: Double, at timeStamp: Date, eligible: [Calibration], profile: Sibionics2CalibrationProfile
    ) -> Double {
        if let value = profile.jugglucoValue(raw, at: timeStamp, anchors: eligible.map(anchor)) {
            return value
        }
        if let latest = eligible.last, latest.slope.isFinite, latest.intercept.isFinite, latest.slope > 0 {
            return latest.slope * raw + latest.intercept
        }
        return raw
    }

    /// The calibrations the live pipeline uses for a reading at `time` (`createNewBgReading`). `calibrations` are oldest first and
    /// without the switched-off and `NoCalibrator` rows. JugglucoNG weighs those of its history window and keeps the sensor's first
    /// one; xDrip+ uses the newest one, however old it is.
    static func applying(_ calibrations: [Calibration], at time: Date, profile: Sibionics2CalibrationProfile) -> [Calibration] {
        let past = calibrations.filter { $0.timeStamp <= time }
        let confident = past.filter { $0.sensorConfidence != 0 && $0.slopeConfidence != 0 }
        let oldest = time.addingTimeInterval(-Double(profile.mode.calibrationHistoryDays) * 24 * 3600)
        let window = past.filter { $0.timeStamp >= oldest }
        guard profile.mode.jugglucoAlgorithm != nil else {
            return confident.last.map { [$0] } ?? window
        }
        if let first = confident.first, !window.contains(where: { $0 === first }) { return [first] + window }
        return window
    }
}

/// The calibrations switched off on the calibration data screen. A switched-off calibration stays stored, so it can be switched
/// on again, but no curve is fitted with it and no reading is evaluated with it. Kept in the defaults rather than in Core Data, so
/// the data model does not change. `Calibration.id` survives a backup, and so does this set.
enum CalibrationDisabledStore {
    static let key = "disabledCalibrationIds"

    static func ids(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>, defaults: UserDefaults = .standard) {
        if ids.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(ids.sorted(), forKey: key)
        }
    }
}

/// Recovers the factory readings left at zero by an older Sibionics calibration path.
/// Each row is evaluated at its own timestamp, so a later fingerstick cannot rewrite history.
enum Sibionics2ReadingRepair {
    static func repair(in context: NSManagedObjectContext, sensor: Sensor, profile: Sibionics2CalibrationProfile) -> Int {
        let mode = profile.mode
        var repaired = 0
        context.performAndWait {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.predicate = NSPredicate(
                format: "sensor == %@ AND calculatedValue == 0 AND rawData > 0 AND calibrationFlag == NO", sensor
            )
            request.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
            let calibrationRequest: NSFetchRequest<Calibration> = Calibration.fetchRequest()
            calibrationRequest.predicate = NSPredicate(format: "sensor == %@", sensor)
            calibrationRequest.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
            guard let readings = try? context.fetch(request),
                  let stored = try? context.fetch(calibrationRequest) else { return }
            let disabled = CalibrationDisabledStore.ids()
            let calibrations = stored.filter { !disabled.contains($0.id) }

            for reading in readings {
                let eligible = calibrations.filter {
                    $0.timeStamp <= reading.timeStamp &&
                        $0.timeStamp >= reading.timeStamp.addingTimeInterval(-TimeInterval(mode.calibrationHistoryDays * 24 * 3600))
                }
                let value = Sibionics2CalibrationValue.calibrated(
                    reading.rawData, at: reading.timeStamp, eligible: eligible, profile: profile
                )
                guard value.isFinite, value > 0 else { continue }
                reading.ageAdjustedRawValue = reading.rawData
                reading.calculatedValue = min(
                    ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValueLimit,
                    max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, value)
                )
                repaired += 1
            }
        }
        return repaired
    }
}

/// Reconciles stock algorithm replay with rows already accepted by the five-minute
/// pipeline. The broad duplicate window is for cadence, not sample identity.
enum Sibionics2PersistedReadingReplay {
    static let sampleTimestampTolerance = Sibionics2Time.secondsPerMinute / 2

    static func matchesSession(_ storedStart: Date, _ detectedStart: Date) -> Bool {
        abs(storedStart.timeIntervalSince(detectedStart)) <= Sibionics2ConnectionPolicy.sessionStartDateTolerance
    }

    static func reconcile(in context: NSManagedObjectContext, sensor: Sensor,
                          glucoseData: [GlucoseData], profile: Sibionics2CalibrationProfile) -> [BgReading] {
        let mode = profile.mode
        var result = [BgReading]()
        context.performAndWait {
            let valid = glucoseData.filter {
                $0.timeStamp.timeIntervalSince1970.isFinite && $0.glucoseLevelRaw.isFinite &&
                    $0.glucoseLevelRaw > 0 && $0.glucoseLevelRaw <= Sibionics2SensorProfile.maximumReportableGlucoseMgDl
            }
            guard let first = valid.map({ $0.timeStamp }).min(),
                  let last = valid.map({ $0.timeStamp }).max() else { return }
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.predicate = NSPredicate(format: "sensor == %@ AND timeStamp >= %@ AND timeStamp <= %@", sensor,
                first.addingTimeInterval(-sampleTimestampTolerance) as NSDate,
                last.addingTimeInterval(sampleTimestampTolerance) as NSDate)
            request.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
            guard let candidates = try? context.fetch(request) else { return }
            var replacements = [(reading: BgReading, raw: Double)]()
            for reading in candidates {
                guard let sample = valid.min(by: {
                    abs($0.timeStamp.timeIntervalSince(reading.timeStamp)) < abs($1.timeStamp.timeIntervalSince(reading.timeStamp))
                }), abs(sample.timeStamp.timeIntervalSince(reading.timeStamp)) < sampleTimestampTolerance,
                      abs(sample.glucoseLevelRaw - reading.rawData) > 0.000001 else { continue }
                replacements.append((reading, sample.glucoseLevelRaw))
            }
            guard !replacements.isEmpty else { return }
            // Ordinary live packets fetch only their timestamp range. Full session
            // recalculation is needed only when an existing factory sample changes.
            request.predicate = NSPredicate(format: "sensor == %@", sensor)
            let calibrationRequest: NSFetchRequest<Calibration> = Calibration.fetchRequest()
            calibrationRequest.predicate = NSPredicate(format: "sensor == %@", sensor)
            calibrationRequest.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
            guard let readings = try? context.fetch(request),
                  let calibrations = try? context.fetch(calibrationRequest) else { return }
            var previousRawValues = [NSManagedObjectID: Double]()
            for replacement in replacements {
                previousRawValues[replacement.reading.objectID] = replacement.reading.rawData
                replacement.reading.rawData = replacement.raw
                replacement.reading.ageAdjustedRawValue = replacement.raw
            }

            // Fingerstick values, IDs and dates remain intact. Rebase the sensor-space
            // inputs using the corrected sample, retaining the original interpolation.
            for calibration in calibrations {
                let reference = readings.first { $0.calibrationFlag && $0.calibration == calibration }
                    ?? calibration.rawTimeStamp.flatMap { date in
                    readings.min { abs($0.timeStamp.timeIntervalSince(date)) < abs($1.timeStamp.timeIntervalSince(date)) }
                        .flatMap { abs($0.timeStamp.timeIntervalSince(date)) < sampleTimestampTolerance ? $0 : nil }
                }
                guard let reference, let oldRaw = previousRawValues[reference.objectID],
                      oldRaw.isFinite, oldRaw > 0 else { continue }
                let ratio = reference.rawData / oldRaw
                calibration.rawValue *= ratio
                calibration.adjustedRawValue *= ratio
                calibration.estimateRawAtTimeOfCalibration *= ratio
            }
            let calibrator = Sibionics2XDripCalibrator()
            // Every row keeps its sensor values up to date, so a switched-off one can be switched on again; only the others apply.
            let disabled = CalibrationDisabledStore.ids()
            let applied = calibrations.filter { !disabled.contains($0.id) }
            calibrator.recalculateStoredCalibrationCurves(applied, historyDays: mode.calibrationHistoryDays)

            var older = [BgReading]()
            for reading in readings where reading.rawData.isFinite && reading.rawData > 0 {
                let eligible = applied.filter {
                    $0.timeStamp <= reading.timeStamp &&
                        $0.timeStamp >= reading.timeStamp.addingTimeInterval(-Double(mode.calibrationHistoryDays) * 24 * 3600)
                }
                if !reading.calibrationFlag {
                    let value = Sibionics2CalibrationValue.calibrated(
                        reading.rawData, at: reading.timeStamp, eligible: eligible, profile: profile
                    )
                    let corrected = value.isFinite && value > 0 ? value : reading.rawData
                    reading.calculatedValue = min(ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValueLimit,
                                                  max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, corrected))
                    reading.calibration = eligible.last
                }
                reading.ageAdjustedRawValue = reading.rawData
                reading.adjustedValue = nil
                reading.smoothedValue = nil
                calibrator.refreshStoredReadingCalculations(for: reading, last3Readings: &older)
                older.insert(reading, at: 0)
                older = Array(older.prefix(3))
                result.append(reading)
            }
        }
        return result
    }
}

/// JugglucoNG's CalibrationMath applied to the factory-corrected value: a single
/// fingerstick is an offset; more use the selected algorithm and weight profile.
final class Sibionics2JugglucoCalibrator: Calibrator {
    private let profile: Sibionics2CalibrationProfile

    init(profile: Sibionics2CalibrationProfile = Sibionics2CalibrationProfile(mode: .jugglucoNG)) {
        self.profile = profile.mode.jugglucoAlgorithm == nil
            ? Sibionics2CalibrationProfile(mode: .jugglucoNG, weighting: profile.weighting,
                                           mgDlPerDisplayUnit: profile.mgDlPerDisplayUnit)
            : profile
    }

    private func calibratedValue(_ value: Double, at timeStamp: Date, anchors: [Sibionics2CalibrationAnchor]) -> Double {
        profile.jugglucoValue(value, at: timeStamp, anchors: anchors) ?? value
    }

    let rawValueDivider = 1.0
    let ageAdjustMentNeeded = false
    let sParams = SlopeParameters(
        LOW_SLOPE_1: 1, LOW_SLOPE_2: 1, HIGH_SLOPE_1: 1, HIGH_SLOPE_2: 1,
        DEFAULT_LOW_SLOPE_LOW: 1, DEFAULT_LOW_SLOPE_HIGH: 1, DEFAULT_SLOPE: 1,
        DEFAULT_HIGH_SLOPE_HIGH: 1, DEFAUL_HIGH_SLOPE_LOW: 1
    )

    func description() -> String { "Sibionics2JugglucoNGCalibrator" }

    func createNewBgReading(
        rawData: Double,
        timeStamp: Date?,
        sensor: Sensor?,
        last3Readings: inout [BgReading],
        lastCalibrationsForActiveSensorInLastXDays: inout [Calibration],
        firstCalibration: Calibration?,
        lastCalibration: Calibration?,
        deviceName: String?,
        nsManagedObjectContext: NSManagedObjectContext
    ) -> BgReading {
        let reading = NoCalibrator().createNewBgReading(
            rawData: rawData,
            timeStamp: timeStamp,
            sensor: sensor,
            last3Readings: &last3Readings,
            lastCalibrationsForActiveSensorInLastXDays: &lastCalibrationsForActiveSensorInLastXDays,
            firstCalibration: firstCalibration,
            lastCalibration: lastCalibration,
            deviceName: deviceName,
            nsManagedObjectContext: nsManagedObjectContext
        )

        // NoCalibrator leaves this field at zero. Manual calibration uses it
        // as the sensor-side value, and Sibionics requires no age adjustment.
        reading.ageAdjustedRawValue = rawData
        let anchors = Self.uniqueAnchors(
            lastCalibrationsForActiveSensorInLastXDays + [firstCalibration].compactMap { $0 }
        )
        let corrected = calibratedValue(
            rawData,
            at: timeStamp ?? Date(),
            anchors: anchors
        )
        reading.calculatedValue = min(
            ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue,
            max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, corrected)
        )
        findSlope(for: reading, last2Readings: &last3Readings)
        return reading
    }

    func initialCalibration(
        firstCalibrationBgValue: Double,
        firstCalibrationTimeStamp: Date,
        secondCalibrationBgValue: Double,
        sensor: Sensor,
        lastBgReadingsWithCalculatedValue0AndForSensor: inout [BgReading],
        deviceName: String?,
        nsManagedObjectContext: NSManagedObjectContext
    ) -> (firstCalibration: Calibration?, secondCalibration: Calibration?) {
        // Repair readings created before the factory value was preserved here.
        for reading in lastBgReadingsWithCalculatedValue0AndForSensor {
            reading.ageAdjustedRawValue = reading.rawData
        }
        let result = Sibionics2XDripCalibrator().initialCalibration(
            firstCalibrationBgValue: firstCalibrationBgValue,
            firstCalibrationTimeStamp: firstCalibrationTimeStamp,
            secondCalibrationBgValue: secondCalibrationBgValue,
            sensor: sensor,
            lastBgReadingsWithCalculatedValue0AndForSensor: &lastBgReadingsWithCalculatedValue0AndForSensor,
            deviceName: deviceName,
            nsManagedObjectContext: nsManagedObjectContext
        )
        let anchors = Self.uniqueAnchors([result.firstCalibration, result.secondCalibration].compactMap { $0 })
        for index in lastBgReadingsWithCalculatedValue0AndForSensor.indices {
            let reading = lastBgReadingsWithCalculatedValue0AndForSensor[index]
            reading.calculatedValue = Self.clampedValue(
                calibratedValue(
                    reading.ageAdjustedRawValue,
                    at: max(reading.timeStamp, result.secondCalibration?.timeStamp ?? firstCalibrationTimeStamp),
                    anchors: anchors
                )
            )
            var olderReadings = Array(lastBgReadingsWithCalculatedValue0AndForSensor.dropFirst(index + 1).prefix(3))
            findSlope(for: reading, last2Readings: &olderReadings)
        }
        return result
    }

    func createNewCalibration(
        bgValue: Double,
        lastBgReading: BgReading?,
        sensor: Sensor,
        lastCalibrationsForActiveSensorInLastXDays: inout [Calibration],
        firstCalibration: Calibration,
        deviceName: String?,
        nsManagedObjectContext: NSManagedObjectContext
    ) -> Calibration? {
        guard let lastBgReading else { return nil }
        lastBgReading.ageAdjustedRawValue = lastBgReading.rawData
        guard let calibration = Sibionics2XDripCalibrator().createNewCalibration(
            bgValue: bgValue,
            lastBgReading: lastBgReading,
            sensor: sensor,
            lastCalibrationsForActiveSensorInLastXDays: &lastCalibrationsForActiveSensorInLastXDays,
            firstCalibration: firstCalibration,
            deviceName: deviceName,
            nsManagedObjectContext: nsManagedObjectContext
        ) else { return nil }

        // The xDrip calibration path already inserts the new calibration into
        // the inout history. Count each stored calibration only once.
        let anchors = Self.uniqueAnchors(
            lastCalibrationsForActiveSensorInLastXDays + [firstCalibration, calibration]
        )
        lastBgReading.calculatedValue = Self.clampedValue(
            calibratedValue(
                lastBgReading.ageAdjustedRawValue,
                at: max(lastBgReading.timeStamp, calibration.timeStamp),
                anchors: anchors
            )
        )
        return calibration
    }

    private static func uniqueAnchors(_ calibrations: [Calibration]) -> [Sibionics2CalibrationAnchor] {
        var seen = Set<NSManagedObjectID>()
        return calibrations.filter { seen.insert($0.objectID).inserted }.map(Sibionics2CalibrationValue.anchor)
    }

    private static func clampedValue(_ value: Double) -> Double {
        min(
            ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue,
            max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, value)
        )
    }
}

/// Deletes calibrations the user no longer wants and recalculates the readings they influenced.
///
/// A `Calibration` refuses deletion while a reading still points at it (`bgreadings` is a deny relationship), so every
/// such reading is first moved to the calibration that applies without the removed ones. Readings taken since the earliest
/// removed calibration are evaluated again from their stored sensor value, the way `Sibionics2PersistedReadingReplay`
/// does after a probe code change; older readings are left alone. The caller saves the context.
enum Sibionics2CalibrationRemoval {
    struct Outcome {
        /// Number of calibrations deleted from the context.
        let removedCount: Int
        /// Readings whose stored values were evaluated again, oldest first.
        let recalculatedReadings: [BgReading]
        /// Timestamp of the earliest removed calibration, nil when nothing was removed.
        let earliestRemoved: Date?
        /// `Calibration.id` values of the removed calibrations.
        let removedIDs: Set<String>
    }

    /// - parameters:
    ///     - ids: `Calibration.id` values to delete; ids that belong to another sensor are ignored. nil deletes every
    ///       calibration of the sensor, also those older than the history window the calibration screen lists
    ///     - profile: calibration family of the sensor, the xDrip+ weighted curve or a JugglucoNG algorithm
    ///     - disabled: the switched-off calibrations, which apply to nothing
    static func remove(ids: Set<String>?, in context: NSManagedObjectContext, sensor: Sensor,
                       profile: Sibionics2CalibrationProfile,
                       disabled: Set<String> = CalibrationDisabledStore.ids()) -> Outcome {
        var outcome = Outcome(removedCount: 0, recalculatedReadings: [], earliestRemoved: nil, removedIDs: [])
        context.performAndWait {
            guard let stored = Sibionics2CalibrationRecalculation.calibrations(of: sensor, in: context) else { return }
            let doomed = ids.map { ids in stored.filter { ids.contains($0.id) } } ?? stored
            guard let earliest = doomed.map({ $0.timeStamp }).min() else { return }
            let doomedIDs = Set(doomed.map { $0.id })
            // A placeholder row (see `isNoCalibratorPlaceholder`) or a switched-off one never changed a reading, so removing
            // only such rows needs no recalculation.
            let recalculationStart = doomed
                .filter { !$0.isNoCalibratorPlaceholder && !disabled.contains($0.id) }
                .map { $0.timeStamp }.min()

            var recalculated = [BgReading]()
            if let recalculationStart {
                guard let readings = Sibionics2CalibrationRecalculation.evaluate(
                    in: context, sensor: sensor, stored: stored, excluded: doomedIDs.union(disabled), touched: doomed,
                    from: recalculationStart, profile: profile
                ) else { return }
                recalculated = readings
            }

            for calibration in doomed {
                // Copy first: clearing the inverse relationship changes the set that is being walked.
                let leftovers = (calibration.bgreadings.allObjects as? [BgReading]) ?? []
                for reading in leftovers { reading.calibration = nil }
                context.delete(calibration)
            }
            outcome = Outcome(removedCount: doomed.count, recalculatedReadings: recalculated, earliestRemoved: earliest,
                              removedIDs: doomedIDs)
        }
        return outcome
    }
}

/// What happens to the readings when the set of calibrations that apply changes: deleting, switching off and on, editing.
enum Sibionics2CalibrationRecalculation {
    /// Every calibration of the sensor, oldest first; nil when the fetch failed. Call it on the context's queue.
    static func calibrations(of sensor: Sensor, in context: NSManagedObjectContext) -> [Calibration]? {
        let request: NSFetchRequest<Calibration> = Calibration.fetchRequest()
        request.predicate = NSPredicate(format: "sensor == %@", sensor)
        request.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
        return try? context.fetch(request)
    }

    /// Fits the curves of the calibrations made since `start` again and evaluates the readings since then, and those still
    /// pointing at a `touched` calibration, with the calibrations that are not `excluded`. Call it on the context's queue.
    /// - returns: the evaluated readings, oldest first; nil when a fetch failed, before anything was changed here
    static func evaluate(
        in context: NSManagedObjectContext, sensor: Sensor, stored: [Calibration], excluded: Set<String>,
        touched: [Calibration], from start: Date, profile: Sibionics2CalibrationProfile
    ) -> [BgReading]? {
        let anchors = stored
            .filter { !excluded.contains($0.id) && !$0.isNoCalibratorPlaceholder }
            .sorted { $0.timeStamp < $1.timeStamp }

        // Fetch everything before changing anything, so a failed fetch leaves the context untouched.
        let readingRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        readingRequest.predicate = NSPredicate(
            format: "sensor == %@ AND (timeStamp >= %@ OR calibration IN %@)", sensor, start as NSDate, touched
        )
        readingRequest.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: true)]
        guard let readings = try? context.fetch(readingRequest) else { return nil }
        var older = [BgReading]()
        if let firstReading = readings.first {
            let seedRequest: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            seedRequest.predicate = NSPredicate(
                format: "sensor == %@ AND timeStamp < %@", sensor, firstReading.timeStamp as NSDate
            )
            seedRequest.sortDescriptors = [NSSortDescriptor(key: "timeStamp", ascending: false)]
            seedRequest.fetchLimit = 3
            guard let seed = try? context.fetch(seedRequest) else { return nil }
            older = seed
        }

        let historyDays = profile.mode.calibrationHistoryDays
        let calibrator = Sibionics2XDripCalibrator()

        // Calibrations made after the changed ones were fitted with them in their history: fit them again. Earlier ones
        // cannot have depended on them, so their numbers stay as they are.
        let untouched = anchors.filter { $0.timeStamp < start }.map {
            (calibration: $0, slope: $0.slope, intercept: $0.intercept, possibleBad: $0.possibleBad)
        }
        calibrator.recalculateStoredCalibrationCurves(anchors, historyDays: historyDays)
        for item in untouched {
            item.calibration.slope = item.slope
            item.calibration.intercept = item.intercept
            item.calibration.possibleBad = item.possibleBad
        }
        for calibration in anchors where calibration.timeStamp >= start {
            let oldest = calibration.timeStamp.addingTimeInterval(-Double(historyDays) * 24 * 3600)
            let history = anchors.filter { $0.timeStamp <= calibration.timeStamp && $0.timeStamp >= oldest }
            Sibionics2XDripCalibrator.repairDegenerateFit(of: calibration, among: history)
        }

        var recalculated = [BgReading]()
        for reading in readings where reading.rawData.isFinite && reading.rawData > 0 {
            if let current = reading.calibration, excluded.contains(current.id) {
                reading.calibrationFlag = false
            }
            // A reading that carries a remaining calibration was made on that fingerstick: evaluate it at the
            // calibration's own time, as `Sibionics2JugglucoCalibrator.createNewCalibration` does.
            let evaluationTime = reading.calibrationFlag
                ? max(reading.timeStamp, reading.calibration?.timeStamp ?? reading.timeStamp)
                : reading.timeStamp
            let eligible = Sibionics2CalibrationValue.applying(anchors, at: evaluationTime, profile: profile)
            let value = Sibionics2CalibrationValue.calibrated(
                reading.rawData, at: evaluationTime, eligible: eligible, profile: profile
            )
            let corrected = value.isFinite && value > 0 ? value : reading.rawData
            reading.calculatedValue = min(
                ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValueLimit,
                max(ConstantsCalibrationAlgorithms.minimumBgReadingCalculatedValue, corrected)
            )
            if !reading.calibrationFlag { reading.calibration = eligible.last }
            reading.ageAdjustedRawValue = reading.rawData
            reading.adjustedValue = nil
            reading.smoothedValue = nil
            calibrator.refreshStoredReadingCalculations(for: reading, last3Readings: &older)
            older.insert(reading, at: 0)
            older = Array(older.prefix(3))
            recalculated.append(reading)
        }
        return recalculated
    }
}

// MARK: - Calibration data screen

/// One fingerstick on the calibration data screen: one `Calibration` row, or the two rows a sensor's first calibration stores.
struct CalibrationDataPoint: Identifiable, Equatable {
    enum Status: Equatable {
        /// The curve a new reading goes through counts this point.
        case used
        /// Switched off by the person.
        case disabled
        /// Outside the history the calibration method counts.
        case older
    }

    /// `Calibration.id` values, oldest first.
    let rowIDs: [String]
    let date: Date
    let fingerstickMgDl: Double
    /// The sensor's own value the fingerstick was paired with.
    let sensorMgDl: Double
    /// What the calibration gives now for that sensor value, nil when no calibration applies.
    let modelMgDl: Double?
    let status: Status

    var id: String { rowIDs.last ?? "" }
    var errorMgDl: Double? { modelMgDl.map { $0 - fingerstickMgDl } }
}

/// A sensor value and the glucose the calibration makes of it.
struct CalibrationCurvePoint: Equatable {
    let sensorMgDl: Double
    let mgDl: Double
}

/// The table, the fit graph and the errors of the calibration data screen.
struct CalibrationData: Equatable {
    /// Newest first.
    let points: [CalibrationDataPoint]
    /// The curve a new reading goes through, empty when no calibration applies.
    let curve: [CalibrationCurvePoint]
    /// Mean and largest |model - fingerstick| over the points that count, nil without any.
    let meanErrorMgDl: Double?
    let maximumErrorMgDl: Double?

    /// A sensor's first calibration stores its value twice, five minutes apart (`Calibrator.initialCalibration`).
    static let firstPairInterval: TimeInterval = 300
    private static let curveSamples = 41
    private static let minimumCurveSpanMgDl = 36.0

    static func load(in context: NSManagedObjectContext, sensor: Sensor, profile: Sibionics2CalibrationProfile,
                     disabled: Set<String> = CalibrationDisabledStore.ids(), now: Date = Date()) -> CalibrationData {
        var data = CalibrationData(points: [], curve: [], meanErrorMgDl: nil, maximumErrorMgDl: nil)
        context.performAndWait {
            guard let stored = Sibionics2CalibrationRecalculation.calibrations(of: sensor, in: context) else { return }
            data = build(stored.filter { !$0.isNoCalibratorPlaceholder }, disabled: disabled, profile: profile, now: now)
        }
        return data
    }

    /// `rows` are the sensor's calibrations that carry a curve, oldest first.
    static func build(_ rows: [Calibration], disabled: Set<String>, profile: Sibionics2CalibrationProfile,
                      now: Date) -> CalibrationData {
        let active = rows.filter { !disabled.contains($0.id) }
        let applying = Sibionics2CalibrationValue.applying(active, at: now, profile: profile)
        let counted = countedIDs(active: active, applying: applying, profile: profile)
        func model(_ sensorMgDl: Double) -> Double? {
            guard !applying.isEmpty else { return nil }
            return Sibionics2CalibrationValue.calibrated(sensorMgDl, at: now, eligible: applying, profile: profile)
        }

        let points: [CalibrationDataPoint] = grouped(rows).reversed().map { group in
            let newest = group[group.count - 1]
            let sensorMgDl = Sibionics2CalibrationValue.anchor(newest).sensorMgDl
            let status: CalibrationDataPoint.Status
            if group.contains(where: { disabled.contains($0.id) }) {
                status = .disabled
            } else {
                status = group.contains(where: { counted.contains($0.id) }) ? .used : .older
            }
            return CalibrationDataPoint(
                rowIDs: group.map { $0.id }, date: newest.timeStamp, fingerstickMgDl: newest.bg,
                sensorMgDl: sensorMgDl, modelMgDl: model(sensorMgDl), status: status
            )
        }

        var curve = [CalibrationCurvePoint]()
        if let low = points.map({ $0.sensorMgDl }).min(), let high = points.map({ $0.sensorMgDl }).max() {
            // 15 % of the span beyond the outermost points on both sides.
            let halfWidth = max(high - low, minimumCurveSpanMgDl) * 0.65
            let from = max((low + high) / 2 - halfWidth, 1)
            let step = ((low + high) / 2 + halfWidth - from) / Double(curveSamples - 1)
            for index in 0 ..< curveSamples {
                let sensorMgDl = from + step * Double(index)
                if let mgDl = model(sensorMgDl) { curve.append(CalibrationCurvePoint(sensorMgDl: sensorMgDl, mgDl: mgDl)) }
            }
        }

        let errors = points.filter { $0.status == .used }.compactMap { $0.errorMgDl }.map { abs($0) }
        return CalibrationData(
            points: points,
            curve: curve,
            meanErrorMgDl: errors.isEmpty ? nil : errors.reduce(0, +) / Double(errors.count),
            maximumErrorMgDl: errors.max()
        )
    }

    /// Rows oldest first, the two rows of a first calibration in one group.
    static func grouped(_ rows: [Calibration]) -> [[Calibration]] {
        var groups = [[Calibration]]()
        for row in rows {
            if let group = groups.last, group.count == 1, group[0].bg == row.bg,
               abs(row.timeStamp.timeIntervalSince(group[0].timeStamp) - firstPairInterval) < 1 {
                groups[groups.count - 1].append(row)
            } else {
                groups.append([row])
            }
        }
        return groups
    }

    /// The rows the current curve counts. JugglucoNG weighs every applying one; xDrip+ fitted its newest curve with the rows of
    /// the history window before it.
    private static func countedIDs(active: [Calibration], applying: [Calibration],
                                   profile: Sibionics2CalibrationProfile) -> Set<String> {
        if profile.mode.jugglucoAlgorithm != nil { return Set(applying.map { $0.id }) }
        guard let newest = applying.last else { return [] }
        let oldest = newest.timeStamp.addingTimeInterval(-Double(profile.mode.calibrationHistoryDays) * 24 * 3600)
        return Set(active.filter { $0.timeStamp >= oldest && $0.timeStamp <= newest.timeStamp }.map { $0.id })
    }
}

/// Switches points of the calibration data screen off and on and changes them. Both evaluate the readings taken since the earliest
/// changed fingerstick again, as deleting does. The caller saves the context, rolls it back when nil or an error comes back after a
/// change, and keeps the returned set of switched-off calibrations once the save worked.
enum Sibionics2CalibrationEditing {
    enum Problem: Error, Equatable {
        /// The calibration is gone or a fetch failed.
        case unavailable
        /// The sensor has no reading near the new time.
        case noReading
    }

    /// How far from the chosen time the reading that goes with a fingerstick may be.
    static let pairingWindow: TimeInterval = 10 * 60
    /// A reading this close to a calibration's raw time is the one it was made with.
    private static let sampleTolerance: TimeInterval = 30

    /// - parameters:
    ///     - ids: the rows of one point
    ///     - disabled: the switched-off calibrations before this change
    static func setEnabled(
        _ enabled: Bool, ids: [String], in context: NSManagedObjectContext, sensor: Sensor,
        profile: Sibionics2CalibrationProfile, disabled: Set<String>
    ) -> Result<(disabled: Set<String>, recalculated: [BgReading]), Problem> {
        var result: Result<(disabled: Set<String>, recalculated: [BgReading]), Problem> = .failure(.unavailable)
        context.performAndWait {
            guard let stored = Sibionics2CalibrationRecalculation.calibrations(of: sensor, in: context) else { return }
            let rows = stored.filter { ids.contains($0.id) }
            guard !rows.isEmpty, rows.count == ids.count, let earliest = rows.map({ $0.timeStamp }).min() else { return }
            var updated = disabled
            if enabled { updated.subtract(ids) } else { updated.formUnion(ids) }
            guard updated != disabled else {
                result = .success((disabled: disabled, recalculated: []))
                return
            }
            if enabled { relink(rows, sensor: sensor, in: context) }
            guard let recalculated = Sibionics2CalibrationRecalculation.evaluate(
                in: context, sensor: sensor, stored: stored, excluded: updated, touched: rows, from: earliest, profile: profile
            ) else { return }
            result = .success((disabled: updated, recalculated: recalculated))
        }
        return result
    }

    /// Gives a point another fingerstick value and, with `date`, another time. A new time also takes the sensor value measured then.
    /// - parameters:
    ///     - ids: the rows of one point, oldest first
    static func edit(
        ids: [String], fingerstickMgDl: Double, date: Date?, in context: NSManagedObjectContext, sensor: Sensor,
        profile: Sibionics2CalibrationProfile, disabled: Set<String>
    ) -> Result<[BgReading], Problem> {
        var result: Result<[BgReading], Problem> = .failure(.unavailable)
        context.performAndWait {
            guard let stored = Sibionics2CalibrationRecalculation.calibrations(of: sensor, in: context) else { return }
            let rows = ids.compactMap { id in stored.first { $0.id == id } }
            guard !rows.isEmpty, rows.count == ids.count, var start = rows.map({ $0.timeStamp }).min() else { return }

            // The readings for a new time are looked up before anything changes.
            var newTimes = [Date]()
            var readings = [BgReading]()
            if let date {
                guard let newest = reading(near: date, sensor: sensor, in: context) else {
                    result = .failure(.noReading)
                    return
                }
                for index in rows.indices {
                    let time = date.addingTimeInterval(-Double(rows.count - 1 - index) * CalibrationData.firstPairInterval)
                    newTimes.append(time)
                    readings.append(reading(near: time, sensor: sensor, in: context) ?? newest)
                }
            }

            for (index, row) in rows.enumerated() {
                row.bg = fingerstickMgDl
                // The confidence `Calibrator.createNewCalibration` gives a fingerstick value.
                row.sensorConfidence = max(((-0.0018 * fingerstickMgDl * fingerstickMgDl) + (0.6657 * fingerstickMgDl) + 36.7505) / 100, 0)
                guard date != nil else { continue }
                // The reading this row was made with loses its mark; it is evaluated again like any other.
                for linked in (row.bgreadings.allObjects as? [BgReading]) ?? [] where linked.calibrationFlag {
                    linked.calibrationFlag = false
                    linked.calibration = nil
                    start = min(start, linked.timeStamp)
                }
                let paired = readings[index]
                let sensorValue = paired.ageAdjustedRawValue > 0 ? paired.ageAdjustedRawValue : paired.rawData
                row.timeStamp = newTimes[index]
                row.rawTimeStamp = paired.timeStamp
                row.rawValue = paired.rawData
                row.adjustedRawValue = sensorValue
                row.estimateRawAtTimeOfCalibration = sensorValue
                if !disabled.contains(row.id), !paired.calibrationFlag {
                    paired.calibrationFlag = true
                    paired.calibration = row
                }
                start = min(start, newTimes[index], paired.timeStamp)
            }

            guard let recalculated = Sibionics2CalibrationRecalculation.evaluate(
                in: context, sensor: sensor, stored: stored, excluded: disabled, touched: rows, from: start, profile: profile
            ) else { return }
            result = .success(recalculated)
        }
        return result
    }

    /// The sensor's reading closest to `date` within `pairingWindow`. Call it on the context's queue.
    static func reading(near date: Date, sensor: Sensor, in context: NSManagedObjectContext,
                        window: TimeInterval = Sibionics2CalibrationEditing.pairingWindow) -> BgReading? {
        let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
        request.predicate = NSPredicate(
            format: "sensor == %@ AND rawData > 0 AND timeStamp >= %@ AND timeStamp <= %@",
            sensor, date.addingTimeInterval(-window) as NSDate, date.addingTimeInterval(window) as NSDate
        )
        return (try? context.fetch(request))?.min {
            abs($0.timeStamp.timeIntervalSince(date)) < abs($1.timeStamp.timeIntervalSince(date))
        }
    }

    /// A switched-off calibration lost the reading it was made with. Mark that reading again when nothing else has it.
    private static func relink(_ rows: [Calibration], sensor: Sensor, in context: NSManagedObjectContext) {
        for row in rows {
            let marked = ((row.bgreadings.allObjects as? [BgReading]) ?? []).contains { $0.calibrationFlag }
            guard !marked, let rawTimeStamp = row.rawTimeStamp,
                  let paired = reading(near: rawTimeStamp, sensor: sensor, in: context, window: sampleTolerance),
                  !paired.calibrationFlag else { continue }
            paired.calibrationFlag = true
            paired.calibration = row
        }
    }
}
