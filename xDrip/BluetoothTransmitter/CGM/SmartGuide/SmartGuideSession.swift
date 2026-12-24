//
//  SmartGuideSession.swift
//  xdrip
//
//  The part of the Accu-Chek SmartGuide driver that needs no radio: the clock arithmetic (sensor start from the
//  status, record time from its offset), which readings are stored, the backfill planner and its limits, the
//  calibration rules, the connection policies, and the per-device state. Ported from xDrip+ (`GluProBle`,
//  `GluProService`, `GluProBackFill`, `GluPro`, `BgReading.bgReadingInsertFromGluPro`; GPL-3.0, see
//  THIRD_PARTY_NOTICES.md). The vectors of `SmartGuideSessionTests` come from `tools/smartguide_reference.py`.
//
//  Where the port differs from xDrip+ (documented in `docs/smartguide.md`):
//  - iOS has no stored history of readings the planner could scan, so the driver keeps a ledger of the record offsets
//    it received and `SmartGuideBackfillPlanner` looks for the newest hole in that ledger instead;
//  - the newest reading counts as a gap only after two periods (a reading is pushed only while the link is up);
//  - a reading flagged as a sensor malfunction or a general device fault is withheld (xDrip+ stores it);
//  - a value of exactly zero is refused (xDrip+ refuses only negative values).
//
//  Never compiled here and never tried on a real sensor.
//

import Foundation

// MARK: - clock

enum SmartGuideClock {

    /// xDrip+ `GluProService`: start + offset minutes, never later than now.
    static func timestamp(startSeconds: Int64, offsetMinutes: Int, now: Int64) -> Int64 {
        return min(startSeconds + Int64(offsetMinutes) * 60, now)
    }

    /// The sensor's own clock reading for `now`, in whole minutes since the session start.
    static func offsetMinutes(startSeconds: Int64, now: Int64) -> Int {
        guard startSeconds > 0, now > startSeconds else { return 0 }
        return Int((now - startSeconds) / 60)
    }

    /// xDrip+ `readStaticParameters`: the session started "time offset" minutes ago.
    static func startFromStatus(timeOffsetMinutes: Int, now: Int64) -> Int64 {
        return now - Int64(timeOffsetMinutes) * 60
    }
}

enum SmartGuideStartPolicy {

    /// xDrip+ compares the sensor's session start label with its own estimate with this margin.
    static let toleranceSeconds: Int64 = 120
    /// A new session is announced to xDrip when its start moved by more than this.
    static let newSessionToleranceSeconds: Int64 = 3600

    /// Every connection estimates the start again from the status, and the minute counter and the two clocks jitter:
    /// the stored start is kept while the estimate is within the tolerance of it.
    static func resolvedStart(stored: Int64, estimated: Int64) -> Int64 {
        guard stored > 0, abs(stored - estimated) <= toleranceSeconds else { return estimated }
        return stored
    }

    /// True when xDrip+ would write the session start time: the sensor's label is more than two minutes away from the start the
    /// status gave.
    static func labelNeedsRewrite(label: Int64?, start: Int64) -> Bool {
        guard let label = label, start > 0 else { return false }
        return abs(start - label) > toleranceSeconds
    }

    static func isNewSession(announced: Int64, start: Int64) -> Bool {
        guard start > 0 else { return false }
        return announced == 0 || abs(start - announced) > newSessionToleranceSeconds
    }
}

// MARK: - which readings are stored

enum SmartGuideReadingDecision: Equatable {
    /// A glucose value in mg/dL.
    case accept(Double)
    /// The sensor says LOW (negative infinity): stored as 38 mg/dL.
    case low
    case skip(Reason)

    enum Reason: String, Equatable {
        case notANumber
        case positiveInfinity
        case notPositive
        case tooHigh
        case sensorFault
    }

    /// The value to hand to xDrip, nil for a skipped reading.
    var mgdl: Double? {
        switch self {
        case .accept(let value): return value
        case .low: return SmartGuideConstants.lowReadingMgdl
        case .skip: return nil
        }
    }
}

enum SmartGuideReadingPolicy {

    static func decide(_ measurement: SmartGuideMeasurement) -> SmartGuideReadingDecision {
        if let annunciation = measurement.annunciation, annunciation.withholdsGlucose {
            return .skip(.sensorFault)
        }
        let glucose = measurement.glucose
        if glucose == -Float.infinity { return .low }
        if glucose.isNaN { return .skip(.notANumber) }
        if glucose.isInfinite { return .skip(.positiveInfinity) }
        let value = SmartGuideSFloat.decimalValue(glucose)
        if value <= 0 { return .skip(.notPositive) }
        if value > SmartGuideConstants.highestStoredMgdl { return .skip(.tooHigh) }
        return .accept(value)
    }
}

// MARK: - ledger of received records and the backfill planner

struct SmartGuideBackfillRange: Equatable, Codable {
    let startMinutes: Int
    let endMinutes: Int
}

enum SmartGuideLedger {

    /// How far back the ledger reaches: the backfill window plus an hour of slack.
    static let reachMinutes = SmartGuideConstants.maximumBackfillMinutes + 60

    /// Adds offsets, drops what is older than the reach and what is later than the sensor's clock allows, sorted and unique.
    static func merged(_ ledger: [Int], adding offsets: [Int], nowOffset: Int) -> [Int] {
        let oldest = nowOffset - reachMinutes
        var unique = Set<Int>()
        for offset in ledger + offsets where offset >= oldest && offset >= 0 {
            unique.insert(offset)
        }
        return unique.sorted()
    }
}

enum SmartGuideBackfillPlanner {

    /// How far an asked range reaches past a hole.
    static let marginMinutes = 5

    /// xDrip+ `GluProBackFill.check` on the ledger: the newest hole of the last eight hours, asked with five minutes of margin on
    /// both sides, nil when nothing is missing. Between two readings a hole is more than one period plus a minute; the newest
    /// reading may be two periods old (plus a minute) before it counts as one.
    static func plan(received: [Int], nowOffset: Int, periodMinutes: Int) -> SmartGuideBackfillRange? {
        let period = max(periodMinutes, 1)
        let tolerance = period + 1
        let headTolerance = 2 * period + 1
        let windowStart = max(0, nowOffset - SmartGuideConstants.maximumBackfillMinutes)
        let inWindow = Set(received).filter { $0 >= windowStart && $0 <= nowOffset }
        var newer = nowOffset
        var allowed = headTolerance
        for offset in inWindow.sorted(by: >) {
            if newer - offset > allowed {
                return range(from: offset - marginMinutes, to: newer + marginMinutes, nowOffset: nowOffset)
            }
            newer = offset
            allowed = tolerance
        }
        if newer - windowStart > allowed {
            return range(from: windowStart - marginMinutes, to: newer + marginMinutes, nowOffset: nowOffset)
        }
        return nil
    }

    private static func range(from start: Int, to end: Int, nowOffset: Int) -> SmartGuideBackfillRange {
        return SmartGuideBackfillRange(startMinutes: max(0, start), endMinutes: min(end, nowOffset + marginMinutes))
    }
}

enum SmartGuideBackfillGate {

    /// xDrip+ "Skipping same backfill as already done in last hour".
    static let repeatInterval: Int64 = 3600
    /// Whatever the range, one request per five minutes: a hole the sensor cannot fill would otherwise be asked for with
    /// every new reading.
    static let minimumInterval: Int64 = 300

    static func allows(range: SmartGuideBackfillRange, lastRange: SmartGuideBackfillRange?, lastRequestSeconds: Int64, now: Int64) -> Bool {
        if lastRequestSeconds > 0 {
            if now - lastRequestSeconds < minimumInterval { return false }
            if let lastRange = lastRange, lastRange == range, now - lastRequestSeconds < repeatInterval { return false }
        }
        return true
    }
}

// MARK: - calibration

struct SmartGuidePendingCalibration: Codable, Equatable {
    /// Whole mg/dL.
    var mgdl: Int
    var timestampSeconds: Int64
}

enum SmartGuideCalibrationOutcome: String, Codable {
    /// Waiting for a link, for the sensor to allow it, or for a reading offset.
    case queued
    /// Written, the sensor has not answered yet.
    case sent
    case accepted
    /// The sensor answered with an error code.
    case refused
    /// The sensor says calibration is not allowed right now (status bit).
    case notAllowed
    /// Waited longer than eight hours, or the reference time is before the session start.
    case expired
}

enum SmartGuideCalibrationPolicy {

    /// xDrip+ `GluPro`: a calibration is taken only between these values.
    static let minimumMgdl = 40
    static let maximumMgdl = 400
    /// ... and only when it was taken at most an hour ago and not in the future.
    static let maximumAgeAtSubmitSeconds: Int64 = 3600
    /// ... and is written only while it is less than eight hours old.
    static let maximumAgeAtWriteSeconds: Int64 = 8 * 3600
    /// The next calibration is announced to the sensor twelve hours after the reference.
    static let nextCalibrationDueSeconds: Int64 = 12 * 3600
    /// A clock that runs a few seconds ahead of the moment the calibration was made does not make it "in the future".
    static let futureToleranceSeconds: Int64 = 5

    static func accept(mgdl: Double, timestamp: Int64, now: Int64) -> SmartGuidePendingCalibration? {
        guard mgdl.isFinite else { return nil }
        let value = Int(mgdl.rounded())
        guard value >= minimumMgdl, value <= maximumMgdl else { return nil }
        guard timestamp <= now + futureToleranceSeconds, now - timestamp <= maximumAgeAtSubmitSeconds else { return nil }
        return SmartGuidePendingCalibration(mgdl: value, timestampSeconds: timestamp)
    }

    enum WriteDecision: Equatable {
        /// Send this frame to the control point.
        case write([UInt8])
        /// Keep it queued (the sensor does not allow a calibration now).
        case wait
        /// Throw it away.
        case drop
    }

    static func decide(pending: SmartGuidePendingCalibration, startSeconds: Int64, now: Int64, calibrationNotAllowed: Bool) -> WriteDecision {
        let age = now - pending.timestampSeconds
        guard age >= -futureToleranceSeconds, age < maximumAgeAtWriteSeconds, startSeconds > 0 else { return .drop }
        let whenOffset = Int((pending.timestampSeconds - startSeconds) / 60)
        let nextOffset = Int((pending.timestampSeconds + nextCalibrationDueSeconds - startSeconds) / 60)
        guard whenOffset > 0, nextOffset <= 0xFFFF else { return .drop }
        if calibrationNotAllowed { return .wait }
        guard let frame = SmartGuideOps.calibration(glucoseMgdl: pending.mgdl, calibrationTimeMinutes: whenOffset, nextCalibrationMinutes: nextOffset) else {
            return .drop
        }
        return .write(frame)
    }
}

// MARK: - connection policy

enum SmartGuidePolicy {

    /// The backoff after a failed link stops growing at the fifth step: 5, 10, 20, 40, 80 seconds.
    static let maxFailureBackoffSteps = 5

    static func failureBackoff(failures: Int) -> TimeInterval {
        let steps = min(max(failures, 1), maxFailureBackoffSteps)
        return 5 * Double(1 << (steps - 1))
    }

    /// The longest wait before asking again for a sensor that has delivered readings.
    static let maximumDeliveringReconnectDelay: TimeInterval = 8

    /// The wait before the next connection attempt after a failed link. A delayed block only runs while the app is awake, in the background about
    /// 10 s after a disconnect, and until it has run nothing is pending that could wake the app. So a sensor that has delivered before is asked for
    /// again within that time. One that has not is being paired with the app in front and keeps the growing pause between pairing prompts.
    static func reconnectDelay(failures: Int, hasDelivered: Bool) -> TimeInterval {
        let backoff = failureBackoff(failures: failures)
        return hasDelivered ? min(backoff, maximumDeliveringReconnectDelay) : backoff
    }

    /// A link that is up but delivers nothing is hung up after two reporting periods plus ten minutes, and never in less than
    /// twenty minutes (the sensor pushes a value every period only while the link is up).
    static func silenceTimeout(periodMinutes: Int) -> TimeInterval {
        let period = max(periodMinutes, 1)
        return max(20 * 60, Double(2 * (period + 5) * 60))
    }

    static let backfillAnswerTimeout: TimeInterval = 30
    static let controlAnswerTimeout: TimeInterval = 10
    /// Pairing waits for a person to type the PIN.
    static let pairingDeadline: TimeInterval = 60
    static let stepDeadline: TimeInterval = 10
    static let subscribeRetryDelay: TimeInterval = 3
    static let maxSubscribeAttempts = 3
}

// MARK: - persisted device state

enum SmartGuideLinkProblem: String, Codable {
    case linkLost
    case notASmartGuide
    case pairingNotCompleted
    case timedOut
    case writeFailed
    case silent
    case invalidPacket
    case crcMismatch
    case sensorFault
    case startUnknown
}

/// Everything the driver learns about one sensor, kept per Bluetooth address in UserDefaults so the device screen can show it
/// without a connection. No secret is stored: the PIN is typed into the system's pairing dialog.
struct SmartGuideDeviceState: Codable, Equatable {
    var advertisedName: String?
    var serial: String?
    var firmware: String?
    var hardware: String?
    var model: String?
    var manufacturer: String?
    /// The session start in unix seconds (0 = unknown), as announced to xDrip.
    var sensorStartSeconds: Int64 = 0
    var announcedStartSeconds: Int64 = 0
    /// The session start label the sensor holds, when it could be read.
    var sessionStartLabelSeconds: Int64?
    /// The sensor's rated session length in hours (Session Run Time).
    var sessionHours: Int?
    /// The communication interval the sensor reported, in minutes.
    var periodMinutes: Int?
    /// Offsets (minutes since the session start) of the records received, for the backfill planner.
    var receivedOffsets: [Int] = []
    var lastBackfill: SmartGuideBackfillRange?
    var lastBackfillSeconds: Int64 = 0
    /// Calibration waiting to be written.
    var pendingCalibration: SmartGuidePendingCalibration?
    var calibrationOutcome: SmartGuideCalibrationOutcome?
    var calibrationOutcomeDate: Date?
    /// The three annunciation octets of the last record or status read.
    var warningOctet: UInt8 = 0
    var calibrationTemperatureOctet: UInt8 = 0
    var statusOctet: UInt8 = 0
    var lastTrendMgdlPerMinute: Double?
    var lastQualityPercent: Double?
    var lastReadingDate: Date?
    var lastReadingMgdl: Double?
    var lastConnectDate: Date?
    var problem: SmartGuideLinkProblem?
    var problemDate: Date?
    /// Off by default: xDrip+ writes the session start time when the sensor's label is more than two minutes off, and the
    /// fork does that only when the person switches it on.
    var writesSessionStart = false
    /// Records withheld as a sensor fault (malfunction or general device fault flag) since the sensor was added.
    var skippedFaultRecords = 0

    var annunciation: SmartGuideAnnunciation {
        return SmartGuideAnnunciation(warning: warningOctet, calibrationTemperature: calibrationTemperatureOctet, status: statusOctet)
    }
}

enum SmartGuideDeviceStore {
    private static let keyPrefix = "smartguide.deviceState."
    private static let lock = NSLock()

    static func load(address: String) -> SmartGuideDeviceState {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(address: address)
    }

    @discardableResult
    static func update(address: String, _ change: (inout SmartGuideDeviceState) -> Void) -> SmartGuideDeviceState {
        lock.lock()
        defer { lock.unlock() }
        var state = loadUnlocked(address: address)
        change(&state)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: keyPrefix + address)
        }
        return state
    }

    static func clear(address: String) {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: keyPrefix + address)
    }

    private static func loadUnlocked(address: String) -> SmartGuideDeviceState {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + address),
              let state = try? JSONDecoder().decode(SmartGuideDeviceState.self, from: data) else {
            return SmartGuideDeviceState()
        }
        return state
    }
}
