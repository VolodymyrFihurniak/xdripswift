import CoreBluetooth
import Foundation
import UserNotifications

enum Sibionics2Time {
    static let secondsPerMinute: TimeInterval = 60
    static let minutesPerHour: TimeInterval = 60
    static let hoursPerDay: TimeInterval = 24
    static let secondsPerHour = secondsPerMinute * minutesPerHour
    static let secondsPerDay = secondsPerHour * hoursPerDay
}

enum Sibionics2SensorProfile {
    static let expectedLifeInDays: Int = 23
    static let sampleInterval: TimeInterval = Sibionics2Time.secondsPerMinute
    static let maximumReportableGlucoseMgDl: Double = 900
    static let expectedLife = TimeInterval(expectedLifeInDays) * Sibionics2Time.secondsPerDay
}

/// Sibionics 1 (GS1 EU, Hematonix, Chinese) lifetime, as in JugglucoNG `SibionicsConstants`.
/// The label says 14 days, but the sensor keeps streaming: JugglucoNG extends every GS1 session
/// automatically to `EXTENDED_CHINESE_LIFETIME_MS` (572 h − 19 min, ≈ 23 days 19 h 41 min) and
/// shows the official end only as information.
enum Sibionics1SensorProfile {
    static let officialLifeInDays: Double = 14
    static let extendedLife: TimeInterval = 572 * Sibionics2Time.secondsPerHour - 19 * Sibionics2Time.secondsPerMinute
    static let extendedLifeInDays: Double = extendedLife / Sibionics2Time.secondsPerDay
    /// JugglucoNG `GS3_EXPECTED_LIFETIME_MS`: 14 days + 36 hours.
    static let gs3Life: TimeInterval = 14 * Sibionics2Time.secondsPerDay + 36 * Sibionics2Time.secondsPerHour
    static let gs3LifeInDays: Double = gs3Life / Sibionics2Time.secondsPerDay
}

/// Valid ranges for decoded V120 readings before they enter the correction algorithm.
enum Sibionics2ReadingValidationPolicy {
    static let minimumIndex = 1
    static let maximumIndex = Sibionics2V120ReadingFormat.maximumIndex
    static let maximumRawGlucoseMmol =
        Sibionics2V120ReadingFormat.maximumEncodedValue / Sibionics2V120ReadingFormat.measurementScale
}

enum Sibionics2CalibrationMode: Int, CaseIterable {
    case xDripPlus = 0
    /// JugglucoNG's default algorithm. The raw value predates the other JugglucoNG modes.
    case jugglucoNG = 1
    case jugglucoMedianSlope = 2
    case jugglucoRobustRegression = 3
    case jugglucoElasticInterpolation = 4
    case jugglucoAdaptiveEnsemble = 5

    static let defaultMode: Self = .xDripPlus
    private static let xDripPlusHistoryWindowInDays = 4

    var title: String {
        switch self {
        case .xDripPlus: return Texts_BluetoothPeripheralView.sibionics2CalibrationXDripPlus
        case .jugglucoNG: return Texts_BluetoothPeripheralView.sibionics2CalibrationJugglucoNG
        case .jugglucoMedianSlope: return Texts_BluetoothPeripheralView.sibionics2CalibrationJugglucoMedianSlope
        case .jugglucoRobustRegression: return Texts_BluetoothPeripheralView.sibionics2CalibrationJugglucoRobust
        case .jugglucoElasticInterpolation: return Texts_BluetoothPeripheralView.sibionics2CalibrationJugglucoElastic
        case .jugglucoAdaptiveEnsemble: return Texts_BluetoothPeripheralView.sibionics2CalibrationJugglucoEnsemble
        }
    }

    /// The JugglucoNG CalibrationMath algorithm, or nil for xDrip's own calibration.
    var jugglucoAlgorithm: Sibionics2JugglucoCalibrationAlgorithm? {
        switch self {
        case .xDripPlus: return nil
        case .jugglucoNG: return .saneWeightedOLS
        case .jugglucoMedianSlope: return .xDripMedianSlope
        case .jugglucoRobustRegression: return .timeWeightedRobustRegression
        case .jugglucoElasticInterpolation: return .elasticTimeWeightedInterpolation
        case .jugglucoAdaptiveEnsemble: return .adaptiveEnsemble
        }
    }

    /// History used by both live glucose recalculation and new calibration creation.
    var calibrationHistoryDays: Int {
        jugglucoAlgorithm == nil ? Self.xDripPlusHistoryWindowInDays : Sibionics2SensorProfile.expectedLifeInDays
    }
}

/// Everything a Sibionics calibration needs: the selected method, JugglucoNG's
/// weight profile and the display unit its constants were tuned for.
struct Sibionics2CalibrationProfile {
    let mode: Sibionics2CalibrationMode
    let weighting: Sibionics2CalibrationWeighting
    let mgDlPerDisplayUnit: Double

    init(
        mode: Sibionics2CalibrationMode,
        weighting: Sibionics2CalibrationWeighting = .defaultWeighting,
        mgDlPerDisplayUnit: Double = 1
    ) {
        self.mode = mode
        self.weighting = weighting
        self.mgDlPerDisplayUnit = mgDlPerDisplayUnit
    }

    static func current(for identifier: String?) -> Sibionics2CalibrationProfile {
        guard let identifier else { return Sibionics2CalibrationProfile(mode: .defaultMode) }
        return Sibionics2CalibrationProfile(
            mode: Sibionics2Configuration.calibrationMode(for: identifier),
            weighting: Sibionics2Configuration.calibrationWeighting(for: identifier),
            mgDlPerDisplayUnit: Sibionics2JugglucoCalibrationMath.currentMgDlPerDisplayUnit
        )
    }

    var calibrationHistoryDays: Int { mode.calibrationHistoryDays }

    /// JugglucoNG-calibrated value, or nil when xDrip's own calibration applies.
    func jugglucoValue(_ value: Double, at timeStamp: Date, anchors: [Sibionics2CalibrationAnchor]) -> Double? {
        guard let algorithm = mode.jugglucoAlgorithm else { return nil }
        return Sibionics2JugglucoCalibrationMath.calibratedValue(
            value, at: timeStamp, anchors: anchors,
            algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: mgDlPerDisplayUnit
        )
    }
}

/// Standard BLE Battery Service, which Sibionics sensors expose next to FF30.
enum Sibionics2Battery {
    static let serviceUUID = CBUUID(string: "180F")
    static let levelCharacteristicUUID = CBUUID(string: "2A19")
    static let refreshInterval: TimeInterval = 6 * Sibionics2Time.secondsPerHour

    /// Battery Level is one unsigned byte holding a percentage.
    static func percentage(from value: Data) -> Int? {
        guard value.count == 1, let level = value.first, level <= 100 else { return nil }
        return Int(level)
    }
}

/// What a Sibionics sensor reports about itself over the standard Bluetooth services, kept per
/// peripheral for its device screen: the Battery Level (read at each connection and every six
/// hours, as JugglucoNG does) and the Device Information strings.
enum Sibionics2DeviceStatus {
    /// Device Information (180A) strings shown on the device screen.
    enum Field: String, CaseIterable {
        case modelNumber = "2A24"
        case firmwareRevision = "2A26"
        case hardwareRevision = "2A27"
        case softwareRevision = "2A28"
        case manufacturerName = "2A29"

        var uuid: CBUUID { CBUUID(string: rawValue) }

        static func field(for uuid: CBUUID) -> Field? { allCases.first { $0.uuid == uuid } }
    }

    private static let prefix = "sibionics2.deviceStatus."

    private static func key(_ name: String, _ identifier: String) -> String { prefix + name + "." + identifier.uppercased() }

    static func setBattery(_ percentage: Int, at date: Date, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard (0...100).contains(percentage) else { return }
        userDefaults.set(percentage, forKey: key("battery", identifier))
        userDefaults.set(date, forKey: key("batteryReadAt", identifier))
    }

    /// The last link problem (JugglucoNG "Last BLE status"): kept until a reading arrives, so the
    /// device screen says why readings stopped instead of only "Disconnected".
    static func setLastLinkProblem(_ text: String?, at date: Date = Date(), for identifier: String, userDefaults: UserDefaults = .standard) {
        if let text {
            userDefaults.set(text, forKey: key("lastLinkProblem", identifier))
            userDefaults.set(date, forKey: key("lastLinkProblemAt", identifier))
        } else {
            userDefaults.removeObject(forKey: key("lastLinkProblem", identifier))
            userDefaults.removeObject(forKey: key("lastLinkProblemAt", identifier))
        }
    }

    static func lastLinkProblem(for identifier: String, userDefaults: UserDefaults = .standard) -> (text: String, date: Date)? {
        guard let text = userDefaults.string(forKey: key("lastLinkProblem", identifier)),
              let date = userDefaults.object(forKey: key("lastLinkProblemAt", identifier)) as? Date else { return nil }
        return (text, date)
    }

    static func battery(for identifier: String, userDefaults: UserDefaults = .standard) -> (percentage: Int, readAt: Date)? {
        guard let percentage = userDefaults.object(forKey: key("battery", identifier)) as? Int,
              let readAt = userDefaults.object(forKey: key("batteryReadAt", identifier)) as? Date else { return nil }
        return (percentage, readAt)
    }

    static func setText(_ text: String?, for field: Field, identifier: String, userDefaults: UserDefaults = .standard) {
        if let text, !text.isEmpty {
            userDefaults.set(text, forKey: key(field.rawValue, identifier))
        } else {
            userDefaults.removeObject(forKey: key(field.rawValue, identifier))
        }
    }

    static func text(_ field: Field, for identifier: String, userDefaults: UserDefaults = .standard) -> String? {
        userDefaults.string(forKey: key(field.rawValue, identifier))
    }

    static func clear(for identifier: String, userDefaults: UserDefaults = .standard) {
        for name in ["battery", "batteryReadAt", "pendingRead"] + Field.allCases.map(\.rawValue)
            + Field.allCases.map({ "skip." + $0.rawValue }) {
            userDefaults.removeObject(forKey: key(name, identifier))
        }
    }

    // The information strings are only for display, so reading them must never cost a session.
    // A sensor that does not answer a GATT read stalls every later request on the link until
    // iOS drops the connection after 30 seconds. So each string is read once per sensor, one
    // at a time, after glucose is streaming; a read that was still unanswered when the session
    // ended is not tried again.

    /// The next string to read: not stored yet and not given up on. A read left unanswered by an
    /// earlier session is given up on here.
    static func nextFieldToRead(for identifier: String, available: [Field], userDefaults: UserDefaults = .standard) -> Field? {
        if let raw = userDefaults.string(forKey: key("pendingRead", identifier)), let unanswered = Field(rawValue: raw) {
            userDefaults.set(true, forKey: key("skip." + unanswered.rawValue, identifier))
            userDefaults.removeObject(forKey: key("pendingRead", identifier))
        }
        return Field.allCases.first {
            available.contains($0) && text($0, for: identifier, userDefaults: userDefaults) == nil
                && !userDefaults.bool(forKey: key("skip." + $0.rawValue, identifier))
        }
    }

    static func beginRead(_ field: Field, for identifier: String, userDefaults: UserDefaults = .standard) {
        userDefaults.set(field.rawValue, forKey: key("pendingRead", identifier))
    }

    /// The sensor answered (with a value, nothing or an error): the read no longer blocks the link.
    static func finishRead(_ field: Field, value: String?, for identifier: String, userDefaults: UserDefaults = .standard) {
        if userDefaults.string(forKey: key("pendingRead", identifier)) == field.rawValue {
            userDefaults.removeObject(forKey: key("pendingRead", identifier))
        }
        if let value, !value.isEmpty {
            setText(value, for: field, identifier: identifier, userDefaults: userDefaults)
        } else {
            userDefaults.set(true, forKey: key("skip." + field.rawValue, identifier))
        }
    }

    /// A Device Information value as text: printable UTF-8 without padding, else hex.
    static func text(from value: Data) -> String? {
        let trimmed = value.prefix { $0 != 0 }
        if let text = String(data: trimmed, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) {
            return text
        }
        return value.isEmpty ? nil : value.map { String(format: "%02X", $0) }.joined()
    }
}

/// A short, persistent history of what happened on a Sibionics sensor's Bluetooth link
/// (JugglucoNG's always-available sensor connection log): connections, disconnects with their
/// error, authentication attempts, stalls and recoveries. Kept per peripheral so an unstable
/// sensor can be diagnosed after the fact, without a developer trace.
enum Sibionics2ConnectionLog {
    struct Entry: Codable, Equatable {
        let date: Date
        let text: String
    }

    static let maximumEntries = 200
    private static let lock = NSLock()

    private static func key(_ identifier: String) -> String { "sibionics2.connectionLog." + identifier.uppercased() }

    static func entries(for identifier: String, userDefaults: UserDefaults = .standard) -> [Entry] {
        guard let data = userDefaults.data(forKey: key(identifier)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    /// Appends an event, dropping the oldest beyond `maximumEntries`. An event equal to the newest
    /// one within ten seconds is not repeated.
    static func add(_ text: String, for identifier: String, at date: Date = Date(), userDefaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        var all = entries(for: identifier, userDefaults: userDefaults)
        if let last = all.last, last.text == text, date.timeIntervalSince(last.date) < 10 { return }
        all.append(Entry(date: date, text: text))
        if all.count > maximumEntries { all.removeFirst(all.count - maximumEntries) }
        if let data = try? JSONEncoder().encode(all) { userDefaults.set(data, forKey: key(identifier)) }
    }

    static func clear(for identifier: String, userDefaults: UserDefaults = .standard) {
        userDefaults.removeObject(forKey: key(identifier))
    }

    /// The whole log as text, oldest first, for copying into a report.
    static func text(for identifier: String, userDefaults: UserDefaults = .standard) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return entries(for: identifier, userDefaults: userDefaults)
            .map { formatter.string(from: $0.date) + "  " + $0.text }.joined(separator: "\n")
    }
}

/// Confirmed wire protocol for a Sibionics 1 peripheral, keyed by iOS BLE UUID.
enum Sibionics1ProtocolMode: Int {
    case chinese = 1
    case v120 = 2
}

/// Retry, timeout, and cadence values for the Sibionics 2 BLE session lifecycle.
enum Sibionics2ConnectionPolicy {
    static let minimumScheduledDelay: TimeInterval = 1
    static let resetWriteRetryDelay: TimeInterval = 5
    static let resetRestartConfirmationDelay: TimeInterval = 15
    static let automaticResetRecheckInterval: TimeInterval = 15 * Sibionics2Time.secondsPerMinute
    static let chinesePollInterval: TimeInterval = Sibionics2Time.secondsPerMinute
    static let chineseDataRetryInterval: TimeInterval = 30
    /// Requests without a first data page before the connection is restarted (three minutes,
    /// the same patience as `readingsStallTimeout`).
    static let maximumChineseDataRetries = 6
    /// JugglucoNG reconnects when streaming has produced no reading for three minutes.
    static let readingsStallTimeout: TimeInterval = 3 * Sibionics2Time.secondsPerMinute

    static let streamingTimeout: TimeInterval = 75
    static let maximumHandshakeReconnectAttempts = 2
    /// JugglucoNG moves to the next key group when authentication draws no response.
    static let authenticationResponseTimeout: TimeInterval = 5
    /// JugglucoNG restarts authentication when a later handshake step is not answered.
    static let handshakeStepTimeout: TimeInterval = 15
    static let maximumHandshakeRestartsPerConnection = 2
    /// Sessions in a row without readings before an address that already produced readings
    /// for this sensor is given up. One lost link proves nothing about the address.
    static let sessionsWithoutReadingsBeforeLeavingConfirmedAddress = 3
    /// A Chinese sensor echoes a request within a second; a session that ends sooner after it
    /// never gave the sensor the chance to answer.
    static let chineseEchoWait: TimeInterval = 10

    /// Whether the session that just ended is a reason to try the next authentication address.
    /// - Chinese Sibionics 1 says itself whether it accepts the address (`echoAcceptsAddress`), so
    ///   only a session that lasted long enough and drew no echo at all counts.
    /// - V120 accepts any address at authentication, so a session without readings counts.
    /// - An address confirmed by readings is only left after several such sessions in a row.
    static func shouldTryNextAuthenticationAddress(
        chinese: Bool,
        echoReceived: Bool,
        secondsSinceRequest: TimeInterval?,
        addressIsConfirmed: Bool,
        sessionsWithoutReadings: Int
    ) -> Bool {
        if chinese {
            guard !echoReceived, let secondsSinceRequest, secondsSinceRequest >= chineseEchoWait else { return false }
        }
        return !addressIsConfirmed || sessionsWithoutReadings >= sessionsWithoutReadingsBeforeLeavingConfirmedAddress
    }

    /// Upper bound on waiting for the Device Information address before authenticating.
    static let deviceInformationTimeout: TimeInterval = 3

    static let historyResponseTimeout: TimeInterval = 90
    static let historyWriteRetryDelay: TimeInterval = 3
    static let maximumHistoryWriteFailures = 3
    static let maximumHistoryReconnectAttempts = 2

    static let sessionStartDateTolerance = 10 * Sibionics2Time.secondsPerMinute

    // How a new sensor session is recognised: JugglucoNG `SibionicsSessionPolicy` and `isV120Current`.
    /// A session that starts less than this after the known one is not a new session.
    static let minimumSessionStartShift = Sibionics2Time.secondsPerHour
    /// Slack between the last minute held and the start of a later session.
    static let lastMinuteSlack = 30 * Sibionics2Time.secondsPerMinute
    static let maximumFutureSessionStart = 5 * Sibionics2Time.secondsPerMinute
    /// 2000-01-01. An earlier session start comes from a clock that was never set.
    static let earliestSessionStart = Date(timeIntervalSince1970: 946_684_800)
    /// How old, and how far ahead of the phone, a minute may be and still be the current one.
    static let currentMinuteMaximumAge: TimeInterval = 90
    static let currentMinuteMaximumLead = 10 * Sibionics2Time.secondsPerMinute
}

/// Stable-session thresholds used by automatic reset.
enum Sibionics2AutoResetReadingPolicy {
    static let minimumComfortableMgDl = 80.0
    static let maximumComfortableMgDl = 180.0
    static let maximumRateMgDlPerMinute = 2.0
    static let maximumReadingAge: TimeInterval = 10 * Sibionics2Time.secondsPerMinute
    static let maximumReadingIntervalMinutes: TimeInterval = 15
}

struct Sibionics2CalibrationAnchor {
    let sensorMgDl: Double
    let fingerstickMgDl: Double
    let timeStamp: Date
}

/// The five calibration algorithms of JugglucoNG's CalibrationMath. JugglucoNG
/// applies the selected one to Sibionics through its integrated calibration lane.
enum Sibionics2JugglucoCalibrationAlgorithm: CaseIterable {
    case saneWeightedOLS
    case xDripMedianSlope
    case timeWeightedRobustRegression
    case elasticTimeWeightedInterpolation
    case adaptiveEnsemble
}

/// JugglucoNG's calibration weight profile: how quickly older fingersticks lose influence.
enum Sibionics2CalibrationWeighting: Int, CaseIterable {
    case fresh = 0
    case balanced = 1
    case stable = 2

    static let defaultWeighting: Self = .fresh

    var title: String {
        switch self {
        case .fresh: return Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingFresh
        case .balanced: return Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingBalanced
        case .stable: return Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingStable
        }
    }

    /// Half-life multiplier for fingersticks before (past) or after (future) the reading.
    func halfLifeScale(isPastPoint: Bool) -> Double {
        switch self {
        case .fresh: return isPastPoint ? 0.45 : 0.65
        case .balanced: return 1
        case .stable: return isPastPoint ? 1.75 : 1.25
        }
    }
}

/// Port of JugglucoNG's CalibrationMath (tk.glucodata.data.calibration), as of its
/// unit-invariance fixes of 24-25 November 2026 (2accdacd1, c7f921e22, 1aed93470,
/// 4733fdadf, 52e4f659c, 5eec769df, c603f69dc).
///
/// JugglucoNG stores calibrations and evaluates the fit in the user's display unit.
/// Its first version used absolute constants (a 0.5 distance scale, a 0.05 residual
/// floor, an anchor snap that looked at one fingerstick), so the same fingersticks
/// gave different values in mg/dL and mmol/L: a fingerstick 10 mg/dL (0.55 mmol/L)
/// away pulled the value by 1 % in mg/dL and by 10 % in mmol/L. Now every distance
/// is divided by a scale taken from the data (`referenceScale`), every floor is a
/// fraction of the glucose value, the regression is centred, and the anchor offset
/// is an influence-weighted mean over all fingersticks (`blendedAnchorOffset`)
/// instead of the offset of the single nearest one, so the prediction is continuous
/// when another fingerstick becomes the nearest.
///
/// Values here arrive in mg/dL and are still converted with `mgDlPerDisplayUnit`
/// (1 for mg/dL, 18.018 for mmol/L), as JugglucoNG does, but the result no longer
/// depends on it beyond floating point rounding (about 1e-13 mg/dL, checked in
/// `Sibionics2ProtocolTests`). Only fingersticks at or before the reading are used,
/// matching JugglucoNG's default locked past history. JugglucoNG also returns a
/// confidence per algorithm; nothing here shows it, so it is not computed.
enum Sibionics2JugglucoCalibrationMath {
    private struct Point {
        let x: Double
        let y: Double
        let time: TimeInterval
    }

    private struct LinearModel {
        let slope: Double
        let intercept: Double
        func predict(_ x: Double) -> Double { slope * x + intercept }
    }

    private static let hour = Sibionics2Time.secondsPerHour
    private static let calibratedValueRange: ClosedRange<Double> = 0...1000

    /// JugglucoNG's unit-invariance constants: the spread of the four models that counts as
    /// disagreement, the hours after which a fingerstick has half its influence on the anchor
    /// offset, the smallest regression spread, and the floors of the distance scale and of the
    /// robust fit's residual scale (the last two are fractions of the glucose value).
    private static let ensembleDispersionFraction = 0.05
    private static let nearestTimeHours = 6.0
    private static let fitDenominatorEpsilon = 1e-14
    private static let scaleFloorFraction = 0.02
    private static let robustMadFloorFraction = 0.0005

    /// The display-unit factor for the current xDrip setting.
    static var currentMgDlPerDisplayUnit: Double {
        UserDefaults.standard.bloodGlucoseUnitIsMgDl ? 1 : ConstantsBloodGlucose.mmollToMgdl
    }

    static func calibratedValue(
        _ value: Double,
        at timeStamp: Date,
        anchors: [Sibionics2CalibrationAnchor],
        algorithm: Sibionics2JugglucoCalibrationAlgorithm = .saneWeightedOLS,
        weighting: Sibionics2CalibrationWeighting = .defaultWeighting,
        mgDlPerDisplayUnit: Double = 1
    ) -> Double {
        guard value.isFinite, value > 0, mgDlPerDisplayUnit.isFinite, mgDlPerDisplayUnit > 0 else { return value }
        let points = anchors
            .filter {
                $0.sensorMgDl.isFinite && $0.sensorMgDl > 0 &&
                    $0.fingerstickMgDl.isFinite && $0.fingerstickMgDl > 0 &&
                    $0.timeStamp <= timeStamp
            }
            .sorted { $0.timeStamp < $1.timeStamp }
            .map {
                Point(x: $0.sensorMgDl / mgDlPerDisplayUnit,
                      y: $0.fingerstickMgDl / mgDlPerDisplayUnit,
                      time: $0.timeStamp.timeIntervalSince1970)
            }
        guard !points.isEmpty else { return value }

        let target = value / mgDlPerDisplayUnit
        let targetTime = timeStamp.timeIntervalSince1970
        let prediction: Double
        if points.count == 1 {
            prediction = target + points[0].y - points[0].x
        } else {
            switch algorithm {
            case .saneWeightedOLS:
                prediction = saneWeightedOLS(target, targetTime, points, weighting)
            case .xDripMedianSlope:
                prediction = xDripMedianSlope(target, targetTime, points, weighting)
            case .timeWeightedRobustRegression:
                prediction = timeWeightedRobustRegression(target, targetTime, points, weighting)
            case .elasticTimeWeightedInterpolation:
                prediction = elasticTimeWeightedInterpolation(target, targetTime, points, weighting)
            case .adaptiveEnsemble:
                prediction = adaptiveEnsemble(target, targetTime, points, weighting)
            }
        }
        // sanitizeCalibratedValue keeps the input when the fit is not finite.
        guard prediction.isFinite else { return value }
        return prediction.clamped(to: calibratedValueRange) * mgDlPerDisplayUnit
    }

    // MARK: - Shared helpers

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// How far fingersticks sit from the reading, in the unit of the data: the median distance,
    /// but at least 2 % of the glucose value (JugglucoNG `referenceScale`). Dividing a distance
    /// by it gives a number that is the same in mg/dL and mmol/L.
    private static func referenceScale(_ points: [Point], _ target: Double) -> Double {
        max(median(points.map { abs($0.x - target) }), abs(target) * scaleFloorFraction, 1e-9)
    }

    /// The mean of every fingerstick's offset (`y - x`), each weighted by 1 / (1 + its distance in
    /// scale units + its distance in hours over `nearestTimeHours`) (JugglucoNG `blendedAnchorOffset`).
    /// Replaces the offset of the single nearest fingerstick, which jumped whenever another one
    /// became the nearest.
    private static func blendedAnchorOffset(
        _ points: [Point], _ target: Double, _ targetTime: TimeInterval, _ scale: Double
    ) -> Double? {
        guard !points.isEmpty else { return nil }
        let influences: [Double] = points.map { (point: Point) -> Double in
            let valueGap: Double = abs(point.x - target) / scale
            let timeGap: Double = abs(point.time - targetTime) / (nearestTimeHours * hour)
            return 1 / (1 + valueGap + timeGap)
        }
        let total = influences.reduce(0, +)
        guard total > 1e-9 else { return nil }
        var weightedOffsets = 0.0
        for (point, influence) in zip(points, influences) {
            weightedOffsets += influence * (point.y - point.x)
        }
        return weightedOffsets / total
    }

    /// The smallest distance to a fingerstick in scale units and in hours, which set how hard the
    /// anchor snap pulls (JugglucoNG `points.minOf { ... }`).
    private static func nearestDistances(
        _ points: [Point], _ target: Double, _ targetTime: TimeInterval, _ scale: Double
    ) -> (scaled: Double, hours: Double) {
        let scaled = points.map { abs($0.x - target) / scale }.min() ?? 0
        let hours = points.map { abs($0.time - targetTime) / hour }.min() ?? 0
        return (scaled, hours)
    }

    private static func temporalWeight(
        _ point: Point, _ targetTime: TimeInterval,
        pastHalfLifeHours: Double, futureHalfLifeHours: Double,
        _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let deltaHours = (targetTime - point.time) / hour
        let isPastPoint = deltaHours >= 0
        let halfLife = (isPastPoint ? pastHalfLifeHours : futureHalfLifeHours)
            * weighting.halfLifeScale(isPastPoint: isPastPoint)
        return pow(0.5, abs(deltaHours) / max(halfLife, 0.1))
    }

    private static func weightedOffset(_ points: [Point], _ weights: [Double]) -> Double {
        var sumWeight = 0.0
        var sumOffset = 0.0
        for (point, weight) in zip(points, weights) {
            let w = max(weight, 0)
            sumWeight += w
            sumOffset += (point.y - point.x) * w
        }
        guard sumWeight > 1e-9 else {
            return points.map { $0.y - $0.x }.reduce(0, +) / Double(points.count)
        }
        return sumOffset / sumWeight
    }

    private static func weightedLinearModel(
        _ points: [Point], _ weights: [Double], slopeRange: ClosedRange<Double>
    ) -> LinearModel? {
        guard points.count == weights.count, !points.isEmpty else { return nil }
        var sumW = 0.0, sumWX = 0.0, sumWY = 0.0
        for (point, weight) in zip(points, weights) {
            let w = max(weight, 0)
            sumW += w
            sumWX += w * point.x
            sumWY += w * point.y
        }
        guard sumW > 1e-9 else { return nil }
        // Centred on the weighted means (JugglucoNG): the old sums of x * x lost the spread
        // of fingersticks that sit close together in mmol/L, and their absolute 1e-9 limit
        // judged the same fingersticks differently in the two units.
        let meanX = sumWX / sumW
        let meanY = sumWY / sumW
        var sxx = 0.0, sxy = 0.0
        for (point, weight) in zip(points, weights) {
            let w = max(weight, 0)
            let dx = point.x - meanX
            sxx += w * dx * dx
            sxy += w * dx * (point.y - meanY)
        }
        if sxx <= fitDenominatorEpsilon * sumW * meanX * meanX { return nil }
        let slope = (sxy / sxx).clamped(to: slopeRange)
        let intercept = meanY - slope * meanX
        guard slope.isFinite, intercept.isFinite else { return nil }
        return LinearModel(slope: slope, intercept: intercept)
    }

    /// Proximity weights of the local fits: time weight times 1 / (1 + (distance / scale)^2).
    private static func localProximityWeights(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], scale: Double,
        pastHalfLifeHours: Double, futureHalfLifeHours: Double, _ weighting: Sibionics2CalibrationWeighting
    ) -> [Double] {
        return points.map { point in
            let timeWeight = temporalWeight(point, targetTime, pastHalfLifeHours: pastHalfLifeHours,
                                            futureHalfLifeHours: futureHalfLifeHours, weighting)
            let proximity = 1 / (1 + pow(abs(point.x - target) / scale, 2))
            return max(timeWeight * proximity, 1e-4)
        }
    }

    private static func dominance(_ weights: [Double]) -> Double {
        (weights.max() ?? 0) / max(weights.reduce(0, +), 1e-6)
    }

    // MARK: - Algorithms

    /// Recency-weighted OLS with local anchor snap (JugglucoNG default).
    private static func saneWeightedOLS(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let newestTime = points.map(\.time).max() ?? targetTime
        let weights = points.map { point -> Double in
            let weight = temporalWeight(point, targetTime, pastHalfLifeHours: 18, futureHalfLifeHours: 6, weighting)
            return point.time == newestTime ? weight * 1.25 : weight
        }
        let model = weightedLinearModel(points, weights, slopeRange: 0.65...1.35)
        let regression = model?.predict(target) ?? (target + weightedOffset(points, weights))
        let scale = referenceScale(points, target)
        guard let offset = blendedAnchorOffset(points, target, targetTime, scale) else { return regression }
        let nearest = nearestDistances(points, target, targetTime, scale)
        let snap = (1 / (1 + nearest.scaled * 2.5)) * (1 / (1 + nearest.hours / 8)) * 0.25
        let anchor = target + offset
        return regression * (1 - snap) + anchor * snap
    }

    /// Theil-Sen style median slope over the twelve fingersticks nearest in time.
    private static func xDripMedianSlope(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let workingSet = Array(points.sorted { abs($0.time - targetTime) < abs($1.time - targetTime) }.prefix(12))
        var slopes = [Double]()
        for i in workingSet.indices {
            for j in workingSet.indices where j > i {
                let dx = workingSet[j].x - workingSet[i].x
                guard abs(dx) > 1e-9 else { continue }
                slopes.append((workingSet[j].y - workingSet[i].y) / dx)
            }
        }
        let offsetFallback: () -> Double = {
            let weights = workingSet.map {
                temporalWeight($0, targetTime, pastHalfLifeHours: 18, futureHalfLifeHours: 6, weighting)
            }
            return target + weightedOffset(workingSet, weights)
        }
        guard !slopes.isEmpty else { return offsetFallback() }
        let slope = median(slopes).clamped(to: 0.60...1.40)
        let intercept = median(workingSet.map { $0.y - slope * $0.x })
        let prediction = slope * target + intercept
        return prediction.isFinite ? prediction : offsetFallback()
    }

    /// Huber-style iteratively reweighted regression.
    private static func timeWeightedRobustRegression(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let baseWeights = points.map {
            temporalWeight($0, targetTime, pastHalfLifeHours: 24, futureHalfLifeHours: 8, weighting)
        }
        guard var model = weightedLinearModel(points, baseWeights, slopeRange: 0.60...1.40) else {
            return target + weightedOffset(points, baseWeights)
        }
        var weights = baseWeights
        // The residual floor is a fraction of the glucose value (0.05 mg/dL or mmol/L was absolute).
        let madFloor = max(abs(target) * robustMadFloorFraction, 1e-9)
        for _ in 0..<4 {
            let residuals = points.map { $0.y - model.predict($0.x) }
            let mad = max(median(residuals.map { abs($0) }), madFloor)
            let scale = max(mad * 1.4826, madFloor)
            weights = baseWeights.indices.map { index in
                let u = residuals[index] / (1.5 * scale)
                let robustWeight = abs(u) <= 1 ? 1 : 1 / abs(u)
                return max(baseWeights[index] * robustWeight, 1e-4)
            }
            model = weightedLinearModel(points, weights, slopeRange: 0.60...1.40) ?? model
        }
        let regression = model.predict(target)
        let offsetFallback = target + weightedOffset(points, weights)
        return regression.isFinite ? regression * 0.85 + offsetFallback * 0.15 : offsetFallback
    }

    /// Local proximity-weighted fit blended with the robust global trend.
    private static func elasticTimeWeightedInterpolation(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let scale = referenceScale(points, target)
        let localWeights = localProximityWeights(target, targetTime, points, scale: scale,
                                                 pastHalfLifeHours: 14, futureHalfLifeHours: 5, weighting)
        let localPrediction = weightedLinearModel(points, localWeights, slopeRange: 0.55...1.45)?.predict(target)
            ?? (target + weightedOffset(points, localWeights))
        let globalPrediction = timeWeightedRobustRegression(target, targetTime, points, weighting)
        let alpha = (0.35 + 0.55 * dominance(localWeights)).clamped(to: 0.35...0.90)
        var blended = localPrediction * alpha + globalPrediction * (1 - alpha)
        if let offset = blendedAnchorOffset(points, target, targetTime, scale) {
            let nearest = nearestDistances(points, target, targetTime, scale)
            let snap = (1 / (1 + nearest.scaled * 3)) * 0.20
            blended = blended * (1 - snap) + (target + offset) * snap
        }
        return blended
    }

    /// Weighted blend of the four models above, favouring robust and local fits when they disagree.
    private static func adaptiveEnsemble(
        _ target: Double, _ targetTime: TimeInterval, _ points: [Point], _ weighting: Sibionics2CalibrationWeighting
    ) -> Double {
        let sane = saneWeightedOLS(target, targetTime, points, weighting)
        let xDrip = xDripMedianSlope(target, targetTime, points, weighting)
        let robust = timeWeightedRobustRegression(target, targetTime, points, weighting)
        let elastic = elasticTimeWeightedInterpolation(target, targetTime, points, weighting)
        let predictions = [sane, xDrip, robust, elastic]
        let center = median(predictions)
        // The spread of the four predictions is judged against the prediction itself: an absolute
        // 1 (mg/dL or mmol/L) meant "far apart" in mmol/L and "the same" in mg/dL.
        let dispersion = predictions.map { abs($0 - center) }.reduce(0, +) / Double(predictions.count)
        let relativeDispersion = center.isFinite && center != 0
            ? max(dispersion / abs(center), 1e-6)
            : 1.0
        let harmony = (1 / (1 + relativeDispersion / ensembleDispersionFraction)).clamped(to: 0.20...1.00)
        let scale = referenceScale(points, target)
        let localDominance = dominance(localProximityWeights(target, targetTime, points, scale: scale,
                                                             pastHalfLifeHours: 12, futureHalfLifeHours: 4, weighting))
        var wSane = 0.20, wXDrip = 0.15, wRobust = 0.30
        var wElastic = 0.35 + 0.20 * localDominance
        if harmony < 0.50 {
            wSane *= 0.85
            wXDrip *= 0.70
            wRobust *= 1.10
            wElastic *= 1.10
        }
        var blended = (sane * wSane + xDrip * wXDrip + robust * wRobust + elastic * wElastic)
            / (wSane + wXDrip + wRobust + wElastic)
        if let offset = blendedAnchorOffset(points, target, targetTime, scale) {
            let nearest = nearestDistances(points, target, targetTime, scale)
            let snap = (1 / (1 + nearest.scaled * 2)) * (1 / (1 + nearest.hours / nearestTimeHours)) * 0.35
            blended = blended * (1 - snap) + (target + offset) * snap
        }
        return blended
    }
}

struct Sibionics2AutoResetReading {
    let glucoseMgDl: Double
    let timeStamp: Date
}

struct Sibionics2AutoResetDecision {
    let resetNow: Bool
    let forced: Bool
}

enum Sibionics2AutoResetPolicy {
    private static let scheduledResetWindowLeadHours: Double = 4
    private static let forcedResetDeadlineGuardHours: Double = 4

    /// The normal reset window opens one day before the sensor profile expires.
    static let scheduledResetAgeDays = Sibionics2SensorProfile.expectedLifeInDays - 1
    static let resetWindowLeadHours = scheduledResetWindowLeadHours
    static let scheduledResetAge = TimeInterval(scheduledResetAgeDays) * Sibionics2Time.secondsPerDay
    static let resetWindowLead = resetWindowLeadHours * Sibionics2Time.secondsPerHour
    static let normalResetAge = scheduledResetAge - resetWindowLead
    static let expectedSensorLifeDays = Sibionics2SensorProfile.expectedLifeInDays
    static let expectedSensorLife = Sibionics2SensorProfile.expectedLife
    static let preExpiryGuardHours = forcedResetDeadlineGuardHours
    static let preExpiryGuard = preExpiryGuardHours * Sibionics2Time.secondsPerHour
    static let defaultEnabled = true

    private static let minimumComfortableMgDl = Sibionics2AutoResetReadingPolicy.minimumComfortableMgDl
    private static let maximumComfortableMgDl = Sibionics2AutoResetReadingPolicy.maximumComfortableMgDl
    private static let maximumRateMgDlPerMinute = Sibionics2AutoResetReadingPolicy.maximumRateMgDlPerMinute
    private static let maximumReadingAge = Sibionics2AutoResetReadingPolicy.maximumReadingAge
    private static let maximumReadingIntervalMinutes = Sibionics2AutoResetReadingPolicy.maximumReadingIntervalMinutes

    static func evaluate(
        now: Date,
        sensorStartDate: Date?,
        enabled: Bool,
        previous: Sibionics2AutoResetReading?,
        latest: Sibionics2AutoResetReading?,
        postponedUntil: Date? = nil
    ) -> Sibionics2AutoResetDecision {
        guard let sensorStartDate,
              sensorStartDate.timeIntervalSince1970.isFinite,
              now >= sensorStartDate else {
            return Sibionics2AutoResetDecision(resetNow: false, forced: false)
        }

        let age = now.timeIntervalSince(sensorStartDate)
        if age >= expectedSensorLife - preExpiryGuard {
            return Sibionics2AutoResetDecision(resetNow: true, forced: true)
        }
        // JugglucoNG SibionicsResetPolicy: "Postpone 2 hours" holds the comfortable reset, never the forced one.
        if let postponedUntil, postponedUntil > now {
            return Sibionics2AutoResetDecision(resetNow: false, forced: false)
        }
        guard enabled,
              age >= normalResetAge,
              let latest,
              latest.timeStamp <= now,
              now.timeIntervalSince(latest.timeStamp) <= maximumReadingAge,
              latest.glucoseMgDl.isFinite,
              (minimumComfortableMgDl...maximumComfortableMgDl).contains(latest.glucoseMgDl),
              let previous,
              previous.timeStamp < latest.timeStamp else {
            return Sibionics2AutoResetDecision(resetNow: false, forced: false)
        }

        let elapsedMinutes = latest.timeStamp.timeIntervalSince(previous.timeStamp) /
            Sibionics2Time.secondsPerMinute
        guard elapsedMinutes > 0, elapsedMinutes <= maximumReadingIntervalMinutes else {
            return Sibionics2AutoResetDecision(resetNow: false, forced: false)
        }
        let rate = (latest.glucoseMgDl - previous.glucoseMgDl) / elapsedMinutes
        return Sibionics2AutoResetDecision(
            resetNow: rate.isFinite && abs(rate) <= maximumRateMgDlPerMinute,
            forced: false
        )
    }
}

/// Sensor-scoped Sibionics controls. CoreBluetooth's UUID is used as the key;
/// it is stable on this iPhone and does not require the sensor MAC address.
enum Sibionics2Configuration {
    private static let prefix = "sibionics2.configuration."
    private static let latestReadingPrefix = "sibionics2.latestReading."
    private static let previousReadingPrefix = "sibionics2.previousReading."

    static func protocolMode(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics1ProtocolMode? {
        guard let key = key("protocolMode", identifier: identifier),
              userDefaults.object(forKey: key) != nil else { return nil }
        return Sibionics1ProtocolMode(rawValue: userDefaults.integer(forKey: key))
    }

    @discardableResult
    static func setProtocolMode(
        _ mode: Sibionics1ProtocolMode?,
        for identifier: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard let key = key("protocolMode", identifier: identifier) else { return false }
        if let mode {
            userDefaults.set(mode.rawValue, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
        return true
    }

    static func calibrationMode(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2CalibrationMode {
        guard let key = key("calibrationMode", identifier: identifier),
              let mode = Sibionics2CalibrationMode(rawValue: userDefaults.integer(forKey: key)) else {
            return Sibionics2CalibrationMode.defaultMode
        }
        return mode
    }

    @discardableResult
    static func setCalibrationMode(
        _ mode: Sibionics2CalibrationMode,
        for identifier: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard let key = key("calibrationMode", identifier: identifier) else { return false }
        userDefaults.set(mode.rawValue, forKey: key)
        return true
    }

    /// The glucose model for this sensor; the manufacturer's algorithm unless another was chosen.
    static func glucoseModel(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2GlucoseModel {
        guard let key = key("glucoseModel", identifier: identifier),
              let raw = (userDefaults.object(forKey: key) as? NSNumber)?.intValue,
              let model = Sibionics2GlucoseModel(rawValue: raw) else { return .stock }
        return model
    }

    static func setGlucoseModel(_ model: Sibionics2GlucoseModel, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("glucoseModel", identifier: identifier) else { return }
        if model == .stock {
            userDefaults.removeObject(forKey: key)
        } else {
            userDefaults.set(model.rawValue, forKey: key)
        }
    }

    /// Factory sensitivity entered by hand; it overrides the probe code, label and name.
    static func manualSensitivity(for identifier: String, userDefaults: UserDefaults = .standard) -> Double? {
        guard let key = key("manualSensitivity", identifier: identifier),
              let value = (userDefaults.object(forKey: key) as? NSNumber)?.doubleValue,
              Sibionics2FactorySensitivity.isSupported(value) else { return nil }
        return value
    }

    static func setManualSensitivity(_ value: Double?, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("manualSensitivity", identifier: identifier) else { return }
        if let value, Sibionics2FactorySensitivity.isSupported(value) {
            userDefaults.set(value, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    /// Short code read from a scanned Sibionics sensor label.
    static func labelShortCode(for identifier: String, userDefaults: UserDefaults = .standard) -> String? {
        guard let key = key("labelShortCode", identifier: identifier),
              let code = userDefaults.string(forKey: key), code.count == 8 else { return nil }
        return code
    }

    static func setLabelShortCode(_ code: String?, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("labelShortCode", identifier: identifier) else { return }
        if let code, code.count == 8 {
            userDefaults.set(code, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    /// The V120 key group whose session produced readings for this sensor.
    static func confirmedKeyGroup(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2KeyGroup? {
        guard let key = key("confirmedKeyGroup", identifier: identifier),
              userDefaults.object(forKey: key) != nil else { return nil }
        return Sibionics2KeyGroup(rawValue: userDefaults.integer(forKey: key))
    }

    static func setConfirmedKeyGroup(_ group: Sibionics2KeyGroup?, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("confirmedKeyGroup", identifier: identifier) else { return }
        if let group {
            userDefaults.set(group.rawValue, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    static func sibionics1Family(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics1Family {
        Sibionics1Family.resolve(
            protocolMode: protocolMode(for: identifier, userDefaults: userDefaults),
            keyGroup: confirmedKeyGroup(for: identifier, userDefaults: userDefaults),
            isGS3: isGS3(for: identifier, userDefaults: userDefaults)
        )
    }

    /// The Sibionics 1 sensor is a GS3 (JugglucoNG Variant.GS3), chosen on the device screen.
    static func isGS3(for identifier: String, userDefaults: UserDefaults = .standard) -> Bool {
        bool("gs3", identifier: identifier, defaultValue: false, userDefaults: userDefaults)
    }

    /// A GS3 speaks V120 only, so its protocol is fixed; switching back lets the sensor be probed again.
    static func setGS3(_ isGS3: Bool, for identifier: String, userDefaults: UserDefaults = .standard) {
        setBool(isGS3, name: "gs3", identifier: identifier, userDefaults: userDefaults)
        setProtocolMode(isGS3 ? .v120 : nil, for: identifier, userDefaults: userDefaults)
    }

    static func calibrationWeighting(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2CalibrationWeighting {
        guard let key = key("calibrationWeighting", identifier: identifier),
              userDefaults.object(forKey: key) != nil,
              let weighting = Sibionics2CalibrationWeighting(rawValue: userDefaults.integer(forKey: key)) else {
            return .defaultWeighting
        }
        return weighting
    }

    @discardableResult
    static func setCalibrationWeighting(
        _ weighting: Sibionics2CalibrationWeighting,
        for identifier: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard let key = key("calibrationWeighting", identifier: identifier) else { return false }
        userDefaults.set(weighting.rawValue, forKey: key)
        return true
    }

    static func autoResetEnabled(for identifier: String, userDefaults: UserDefaults = .standard) -> Bool {
        guard let key = key("autoReset", identifier: identifier) else { return false }
        guard userDefaults.object(forKey: key) != nil else {
            return Sibionics2AutoResetPolicy.defaultEnabled
        }
        return userDefaults.bool(forKey: key)
    }

    @discardableResult
    static func setAutoResetEnabled(
        _ enabled: Bool,
        for identifier: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard let key = key("autoReset", identifier: identifier) else { return false }
        userDefaults.set(enabled, forKey: key)
        return true
    }

    static func probeCode(for identifier: String, userDefaults: UserDefaults = .standard) -> String? {
        guard let key = key("probeCode", identifier: identifier),
              let code = userDefaults.string(forKey: key) else { return nil }
        let normalized = normalizeProbeCode(code)
        return Sibionics2FactorySensitivity.decodeProbe(normalized) == nil ? nil : normalized
    }

    @discardableResult
    static func setProbeCode(
        _ code: String?,
        for identifier: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard let key = key("probeCode", identifier: identifier) else { return false }
        let normalized = normalizeProbeCode(code ?? "")
        if normalized.isEmpty {
            userDefaults.removeObject(forKey: key)
            return true
        }
        guard Sibionics2FactorySensitivity.decodeProbe(normalized) != nil else { return false }
        userDefaults.set(normalized, forKey: key)
        return true
    }

    static func latestReading(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2AutoResetReading? {
        reading(for: identifier, prefix: latestReadingPrefix, userDefaults: userDefaults)
    }

    static func previousReading(for identifier: String, userDefaults: UserDefaults = .standard) -> Sibionics2AutoResetReading? {
        reading(for: identifier, prefix: previousReadingPrefix, userDefaults: userDefaults)
    }

    static func recordReading(_ reading: Sibionics2AutoResetReading, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let latestKey = compoundKey(latestReadingPrefix, identifier: identifier),
              let previousKey = compoundKey(previousReadingPrefix, identifier: identifier),
              reading.glucoseMgDl.isFinite, reading.glucoseMgDl > 0 else { return }
        if let latest = self.reading(for: identifier, prefix: latestReadingPrefix, userDefaults: userDefaults) {
            guard reading.timeStamp > latest.timeStamp else { return }
            userDefaults.set(latest.glucoseMgDl, forKey: previousKey + ".value")
            userDefaults.set(latest.timeStamp.timeIntervalSince1970, forKey: previousKey + ".time")
        }
        userDefaults.set(reading.glucoseMgDl, forKey: latestKey + ".value")
        userDefaults.set(reading.timeStamp.timeIntervalSince1970, forKey: latestKey + ".time")
    }

    static func resetRequested(for identifier: String, userDefaults: UserDefaults = .standard) -> Bool {
        bool("resetRequested", identifier: identifier, defaultValue: false, userDefaults: userDefaults)
    }

    static func requestReset(for identifier: String, userDefaults: UserDefaults = .standard) {
        setBool(true, name: "resetRequested", identifier: identifier, userDefaults: userDefaults)
    }

    static func clearResetRequest(for identifier: String, userDefaults: UserDefaults = .standard) {
        setBool(false, name: "resetRequested", identifier: identifier, userDefaults: userDefaults)
    }

    static func awaitingResetRestart(for identifier: String, userDefaults: UserDefaults = .standard) -> Bool {
        bool("awaitingResetRestart", identifier: identifier, defaultValue: false, userDefaults: userDefaults)
    }

    static func markResetSent(for identifier: String, userDefaults: UserDefaults = .standard) {
        clearResetRequest(for: identifier, userDefaults: userDefaults)
        setBool(true, name: "awaitingResetRestart", identifier: identifier, userDefaults: userDefaults)
        setBool(true, name: "probeAfterReset", identifier: identifier, userDefaults: userDefaults)
    }

    static func resetProbePending(for identifier: String, userDefaults: UserDefaults = .standard) -> Bool {
        bool("probeAfterReset", identifier: identifier, defaultValue: false, userDefaults: userDefaults)
    }

    static func clearResetRestart(for identifier: String, userDefaults: UserDefaults = .standard) {
        setBool(false, name: "awaitingResetRestart", identifier: identifier, userDefaults: userDefaults)
        setBool(false, name: "probeAfterReset", identifier: identifier, userDefaults: userDefaults)
        clearResetRequest(for: identifier, userDefaults: userDefaults)
    }

    private static func reading(for identifier: String, prefix: String, userDefaults: UserDefaults) -> Sibionics2AutoResetReading? {
        guard let key = compoundKey(prefix, identifier: identifier),
              let value = userDefaults.object(forKey: key + ".value") as? Double,
              let timestamp = userDefaults.object(forKey: key + ".time") as? Double,
              value.isFinite, value > 0, timestamp.isFinite else { return nil }
        return Sibionics2AutoResetReading(glucoseMgDl: value, timeStamp: Date(timeIntervalSince1970: timestamp))
    }

    /// "Postpone 2 hours" from the reset reminder: no comfortable automatic reset before this.
    static func resetPostponedUntil(for identifier: String, userDefaults: UserDefaults = .standard) -> Date? {
        guard let key = key("resetPostponedUntil", identifier: identifier) else { return nil }
        return userDefaults.object(forKey: key) as? Date
    }

    static func setResetPostponedUntil(_ date: Date?, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("resetPostponedUntil", identifier: identifier) else { return }
        if let date { userDefaults.set(date, forKey: key) } else { userDefaults.removeObject(forKey: key) }
    }

    /// When the reset reminder last scheduled (or showed) its notification.
    static func resetReminderScheduledFor(for identifier: String, userDefaults: UserDefaults = .standard) -> Date? {
        guard let key = key("resetReminderScheduledFor", identifier: identifier) else { return nil }
        return userDefaults.object(forKey: key) as? Date
    }

    static func setResetReminderScheduledFor(_ date: Date?, for identifier: String, userDefaults: UserDefaults = .standard) {
        guard let key = key("resetReminderScheduledFor", identifier: identifier) else { return }
        if let date { userDefaults.set(date, forKey: key) } else { userDefaults.removeObject(forKey: key) }
    }

    private static func bool(_ name: String, identifier: String, defaultValue: Bool, userDefaults: UserDefaults) -> Bool {
        guard let key = key(name, identifier: identifier) else { return defaultValue }
        return userDefaults.object(forKey: key) == nil ? defaultValue : userDefaults.bool(forKey: key)
    }

    private static func setBool(_ value: Bool, name: String, identifier: String, userDefaults: UserDefaults) {
        guard let key = key(name, identifier: identifier) else { return }
        userDefaults.set(value, forKey: key)
    }

    private static func key(_ name: String, identifier: String) -> String? {
        guard let normalized = normalizedIdentifier(identifier) else { return nil }
        return prefix + name + "." + normalized
    }

    private static func compoundKey(_ keyPrefix: String, identifier: String) -> String? {
        guard let normalized = normalizedIdentifier(identifier) else { return nil }
        return keyPrefix + normalized
    }

    private static func normalizedIdentifier(_ identifier: String) -> String? {
        let normalized = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    private static func normalizeProbeCode(_ code: String) -> String {
        String(code.uppercased().filter { $0.isLetter || $0.isNumber })
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}


/// JugglucoNG `SibionicsResetReminder` for Sibionics 2: a notification four hours before the reset
/// point (22 days), repeated no sooner than every 2 hours while the sensor still runs its session,
/// with "Reset sensor" and "Postpone 2 hours". The postponement holds only the comfortable
/// automatic reset; the forced one before the sensor ends still happens. iOS delivers a scheduled
/// notification while the app is suspended, so the reminder needs no running timer.
enum Sibionics2ResetReminder {
    static let categoryIdentifier = "sibionics2.resetReminder"
    static let resetActionIdentifier = "sibionics2.resetReminder.resetNow"
    static let postponeActionIdentifier = "sibionics2.resetReminder.postpone"
    static let notificationPrefix = "sibionics2.resetReminder."
    static let addressUserInfoKey = "sibionics2Address"
    static let repeatInterval: TimeInterval = 2 * 60 * 60
    static let postponeInterval: TimeInterval = 2 * 60 * 60

    static func reminderAt(sensorStartDate: Date) -> Date {
        sensorStartDate.addingTimeInterval(Sibionics2AutoResetPolicy.normalResetAge)
    }

    static func dueAt(sensorStartDate: Date) -> Date {
        sensorStartDate.addingTimeInterval(Sibionics2AutoResetPolicy.scheduledResetAge)
    }

    static func hardDeadline(sensorStartDate: Date) -> Date {
        sensorStartDate.addingTimeInterval(Sibionics2AutoResetPolicy.expectedSensorLife - Sibionics2AutoResetPolicy.preExpiryGuard)
    }

    /// When the next reminder should show; nil once the forced reset is due.
    static func nextReminderDate(sensorStartDate: Date, now: Date, postponedUntil: Date?, lastScheduledFor: Date?) -> Date? {
        var fire = reminderAt(sensorStartDate: sensorStartDate)
        if let postponedUntil, postponedUntil > fire { fire = postponedUntil }
        // A reminder that has already shown repeats no sooner than two hours later.
        if let lastScheduledFor, lastScheduledFor <= now, lastScheduledFor >= reminderAt(sensorStartDate: sensorStartDate) {
            fire = max(fire, lastScheduledFor.addingTimeInterval(repeatInterval))
        }
        return fire < hardDeadline(sensorStartDate: sensorStartDate) ? fire : nil
    }

    /// JugglucoNG's text: hours to the reset point, or to the forced reset once that has passed.
    static func hoursLeft(sensorStartDate: Date, at date: Date) -> Int {
        let due = dueAt(sensorStartDate: sensorStartDate)
        let deadline = due > date ? due : hardDeadline(sensorStartDate: sensorStartDate)
        return Int((max(0, deadline.timeIntervalSince(date)) / 3600).rounded(.up))
    }

    static func postponedUntil(sensorStartDate: Date, now: Date) -> Date {
        min(now.addingTimeInterval(postponeInterval), max(now, hardDeadline(sensorStartDate: sensorStartDate)))
    }

    static func notificationIdentifier(for address: String) -> String {
        notificationPrefix + address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Schedules (or moves) the reminder of the sensor at `address`.
    static func schedule(for address: String, sensorStartDate: Date, now: Date = Date(), userDefaults: UserDefaults = .standard) {
        let lastScheduledFor = Sibionics2Configuration.resetReminderScheduledFor(for: address, userDefaults: userDefaults)
        guard let fire = nextReminderDate(sensorStartDate: sensorStartDate, now: now,
                                          postponedUntil: Sibionics2Configuration.resetPostponedUntil(for: address, userDefaults: userDefaults),
                                          lastScheduledFor: lastScheduledFor) else {
            cancel(for: address, userDefaults: userDefaults, keepsHistory: true)
            return
        }
        guard fire != lastScheduledFor else { return }
        Sibionics2Configuration.setResetReminderScheduledFor(fire, for: address, userDefaults: userDefaults)

        let content = UNMutableNotificationContent()
        content.title = Texts_BluetoothPeripheralView.sibionics2ResetReminderTitle
        content.body = String(format: Texts_BluetoothPeripheralView.sibionics2ResetReminderText,
                              hoursLeft(sensorStartDate: sensorStartDate, at: fire))
        content.sound = .default
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = [addressUserInfoKey: address]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSince(now)), repeats: false)
        let center = UNUserNotificationCenter.current()
        registerCategory(center: center)
        center.add(UNNotificationRequest(identifier: notificationIdentifier(for: address), content: content, trigger: trigger),
                   withCompletionHandler: nil)
    }

    /// Removes the reminder; after a reset (`keepsHistory` false) the postponement goes too.
    static func cancel(for address: String, userDefaults: UserDefaults = .standard, keepsHistory: Bool = false) {
        let identifier = notificationIdentifier(for: address)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        guard !keepsHistory else { return }
        Sibionics2Configuration.setResetReminderScheduledFor(nil, for: address, userDefaults: userDefaults)
        Sibionics2Configuration.setResetPostponedUntil(nil, for: address, userDefaults: userDefaults)
    }

    private static func registerCategory(center: UNUserNotificationCenter) {
        center.getNotificationCategories { existing in
            guard !existing.contains(where: { $0.identifier == categoryIdentifier }) else { return }
            var categories = existing
            categories.insert(UNNotificationCategory(
                identifier: categoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: resetActionIdentifier, title: Texts_BluetoothPeripheralView.sibionics2ResetTitle,
                                         options: [.destructive]),
                    UNNotificationAction(identifier: postponeActionIdentifier,
                                         title: Texts_BluetoothPeripheralView.sibionics2ResetReminderPostpone, options: [])
                ],
                intentIdentifiers: [], options: []))
            center.setNotificationCategories(categories)
        }
    }
}
