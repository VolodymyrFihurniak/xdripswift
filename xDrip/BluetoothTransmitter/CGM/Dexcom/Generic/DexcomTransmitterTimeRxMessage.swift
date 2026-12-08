import Foundation

struct DexcomTransmitterTimeRxMessage {
    
    /// transmitter start time
    public let transmitterStartDate: Date
    
    /// sensor start time
    public let sensorStartDate: Date?
    
    /// Raw clock values identify a session independently of the phone's wall clock.
    let transmitterTime: UInt32
    let sensorStartCounter: UInt32?

    init?(data: Data, receivedAt: Date = Date()) {
        
        guard data.count >= 6 else { return nil }
        
        guard data.starts(with: .transmitterTimeRx) else {return nil}
        
        transmitterTime = data.subdata(in: 2..<6).to(UInt32.self)
        transmitterStartDate = receivedAt - TimeInterval(data.subdata(in: 2..<6).to(Int32.self))
        
        if data.count >= 10 {
            
            let counter = data.subdata(in: 6..<10).to(UInt32.self)
            // Keep legacy date parsing unchanged. Only use plausible, non-sentinel counters
            // for identity matching; incomplete/invalid clocks retain the existing behaviour.
            sensorStartCounter = counter > 0 && counter <= transmitterTime && transmitterTime <= UInt32(Int32.max) ? counter : nil
            sensorStartDate = transmitterStartDate + TimeInterval(data.subdata(in: 6..<10).to(Int32.self))
            
        } else {
            
            sensorStartDate = nil
            sensorStartCounter = nil
            
        }
        
    }
    
    /// - seconds the running session has lasted, on the transmitter's own clock (xDrip+ `TransmitterTimeRxMessage.getSessionDuration`)
    /// - nil when the transmitter reports no plausible session start, or a session that starts at this very moment (xDrip+ `sessionInProgress`)
    var sessionDuration: TimeInterval? {
        
        guard let sensorStartCounter, sensorStartCounter != transmitterTime else { return nil }
        
        // the counter is never larger than the transmitter time, see the initializer
        return TimeInterval(transmitterTime - sensorStartCounter)
        
    }
    
}

/// Runtime identity for the active G5/G6/ONE session. Its date binds it to the current
/// internal sensor; start/stop also clears it so explicit lifecycle changes retain their resets.
struct DexcomSensorSessionIdentity: Codable, Equatable {
    let transmitterID: String
    let startCounter: UInt32
    let lastTransmitterTime: UInt32
    let activeSensorStartDate: Date

    func matches(transmitterID: String, clock: DexcomTransmitterTimeRxMessage) -> Bool {
        return self.transmitterID == transmitterID
            && clock.sensorStartCounter == startCounter
            // A reset/replacement (including an Anubis clock restart) must not inherit an
            // identity from the previous clock epoch. Fall back to normal session detection.
            && clock.transmitterTime >= lastTransmitterTime
    }

    func resolvedStartDate(transmitterID: String, clock: DexcomTransmitterTimeRxMessage, activeStartDate: Date?) -> Date? {
        guard matches(transmitterID: transmitterID, clock: clock),
              activeStartDate == activeSensorStartDate else { return nil }
        // The counter is unchanged: receipt latency or a phone-clock correction does not
        // constitute a new sensor. Keep the established date, calibration and adjustment context.
        return activeSensorStartDate
    }
}

// MARK: - Preemptive session restart ("time travel")

/// - Restarts a Dexcom G6 session ahead of its end, with a start time in the past, so that the sensor goes on without the warm-up gap
/// - Ported from xDrip+ (`g5model/Ob1G5StateMachine` `restartSensorWithTimeTravel` and the `TransmitterTimeRxMessage` case, `g5model/FirmwareCapability`, GPL-3.0, see THIRD_PARTY_NOTICES.md)
/// - **Off-label and firmware dependent**: the transmitter is asked for a session start in the past, which Dexcom does not support. It is switched on per transmitter by the user, never by default
enum DexcomG6PreemptiveRestart {

    /// xDrip+ `restartDaysThreshold`: a G6 session is restarted once it is older than 9 days (xDrip+ restarts a G5 after 6, this port is for the G6 only)
    static let sessionAgeToRestartAt: TimeInterval = 9 * 86_400

    /// xDrip+ `Constants.MONTH_IN_MS`: a session of 30 days or more is left alone, such a clock value is not a real session
    static let sessionAgeToIgnoreFrom: TimeInterval = 30 * 86_400

    /// xDrip+ `restartSensorWithTimeTravel()`: the start is put 2 hours less 10 minutes back, so the 2 hour warm-up ends 10 minutes after the restart
    static let standardRewind: TimeInterval = 2 * 3_600 - 10 * 60

    /// xDrip+ extended time-travel: the start is put 3 days and 2 hours back, so the new session does not look young. Only firmware 1.6.5.25 is known to take it
    static let extendedRewind: TimeInterval = 3 * 86_400 + 2 * 3_600

    /// xDrip+ sends the start with the transmitter clock value of one second after the requested start time (the stop is at the start time itself)
    static let startClockOffset: TimeInterval = 1

    /// Not in xDrip+: the least time between two restart requests of one transmitter. Without it a transmitter that ignores the commands would be asked again at every connection
    static let minimumTimeBetweenRequests: TimeInterval = 6 * 3_600

    /// Not in xDrip+: a request that is not completed after this long is dropped, the app then treats the session like any other change of the transmitter's session
    static let requestLifetime: TimeInterval = 3 * 3_600

    /// Not in xDrip+: how many start commands one request may use
    static let maximumStartAttempts = 3

    /// the session start counter that the transmitter reports afterwards may differ this many seconds from the one that was sent
    static let startCounterTolerance: Int64 = 120

    /// xDrip+ `KNOWN_G6_FIRMWARES` and `KNOWN_G6_REV2_RAW_FIRMWARES`, the versions for which `isFirmwarePreemptiveRestartCapable` is true.
    /// xDrip+ also accepts a transmitter whose firmware was never read; this port waits for the firmware instead, so nothing is sent to an unknown transmitter
    static let capableFirmwareVersions: Set<String> = ["1.6.5.23", "1.6.5.25", "1.6.5.27", "2.18.2.67"]

    /// xDrip+ `KNOWN_TIME_TRAVEL_TESTED`
    static let extendedTimeTravelFirmwareVersions: Set<String> = ["1.6.5.25"]

    static func isCapable(firmware: String?) -> Bool {
        guard let firmware else { return false }
        return capableFirmwareVersions.contains(firmware)
    }

    static func supportsExtendedTimeTravel(firmware: String?) -> Bool {
        guard let firmware else { return false }
        return extendedTimeTravelFirmwareVersions.contains(firmware)
    }

    /// xDrip+: the session is older than the restart age and younger than a month
    static func isDue(sessionDuration: TimeInterval?) -> Bool {
        guard let sessionDuration else { return false }
        return sessionDuration > sessionAgeToRestartAt && sessionDuration < sessionAgeToIgnoreFrom
    }

    /// the session start that is asked for (xDrip+ `when`)
    static func requestedStartDate(now: Date, extended: Bool) -> Date {
        return now.addingTimeInterval(-(extended ? extendedRewind : standardRewind))
    }

    static func mayRequest(lastRequest: Date?, now: Date) -> Bool {
        guard let lastRequest else { return true }
        return now.timeIntervalSince(lastRequest) >= minimumTimeBetweenRequests
    }

}

/// One restart request, kept between connections because the stop and the start are separate commands and the link can be lost between them
struct DexcomG6PreemptiveRestartRecord: Codable, Equatable {

    enum Stage: String, Codable {
        /// the stop command still has to be sent
        case stopToSend
        /// the stop was sent, its answer is awaited
        case stopSent
        /// the transmitter answered the stop (whatever the answer was), the start command still has to be sent
        case startToSend
        /// the start was sent, its answer is awaited
        case startSent
        /// the transmitter accepted the start, the next transmitter time confirms it
        case startAnswered
    }

    enum Action: Equatable {
        case sendStop
        case sendStart
        /// a command was sent, its answer is awaited
        case wait
        /// the transmitter accepted the start: the normal flow goes on, it reads the transmitter time that confirms the new session
        case proceed
        case giveUp
    }

    let transmitterID: String

    /// the start date of the xDrip4iOS sensor that goes on through the restart
    let activeSensorStartDate: Date

    let requestedAt: Date

    /// xDrip+ `when`: the time of the stop and the start time sent with the start
    private(set) var requestedStartDate: Date

    /// the transmitter clock value that was sent with the latest start command
    private(set) var expectedStartCounter: Int64?

    private(set) var stage: Stage

    private(set) var startAttempts: Int

    /// true once the start was refused and is asked for again at the present time
    private(set) var startsWithoutRewind: Bool

    init(transmitterID: String, activeSensorStartDate: Date, requestedStartDate: Date, now: Date) {
        self.transmitterID = transmitterID
        self.activeSensorStartDate = activeSensorStartDate
        self.requestedAt = now
        self.requestedStartDate = requestedStartDate
        self.expectedStartCounter = nil
        self.stage = .stopToSend
        self.startAttempts = 0
        self.startsWithoutRewind = false
    }

    func isExpired(now: Date) -> Bool {
        return now.timeIntervalSince(requestedAt) > DexcomG6PreemptiveRestart.requestLifetime
    }

    func nextAction() -> Action {
        switch stage {
        case .stopToSend:
            return .sendStop
        case .startToSend:
            return startAttempts < DexcomG6PreemptiveRestart.maximumStartAttempts ? .sendStart : .giveUp
        case .stopSent, .startSent:
            return .wait
        case .startAnswered:
            return .proceed
        }
    }

    /// the transmitter clock value that goes with the start command (xDrip+: the clock value of the start time plus one second)
    func startTransmitterTime(transmitterStartDate: Date) -> Int {
        let startMoment = requestedStartDate.addingTimeInterval(DexcomG6PreemptiveRestart.startClockOffset)
        return Int(startMoment.timeIntervalSince1970 - transmitterStartDate.timeIntervalSince1970)
    }

    mutating func stopWasSent() {
        stage = .stopSent
    }

    /// xDrip+ queues the start behind the stop and sends it whatever the stop answered (a stop without a session answers "no session in progress")
    mutating func stopWasAnswered() {
        guard stage == .stopSent else { return }
        stage = .startToSend
    }

    mutating func startWasSent(startTransmitterTime: Int) {
        stage = .startSent
        startAttempts += 1
        expectedStartCounter = Int64(startTransmitterTime)
    }

    /// - accepted: the transmitter will report the new session, see `rebinding`
    /// - refused: asked again once with the start at the present time (a plain restart with its warm-up, the sensor goes on), refused again: give up
    mutating func startWasAnswered(accepted: Bool, now: Date) {
        guard stage == .startSent else { return }
        if accepted {
            stage = .startAnswered
        } else if !startsWithoutRewind {
            startsWithoutRewind = true
            requestedStartDate = now
            stage = .startToSend
        } else {
            startAttempts = DexcomG6PreemptiveRestart.maximumStartAttempts
            stage = .startToSend
        }
    }

    /// the link was lost: a command that was sent without an answer is sent again
    mutating func linkWasLost() {
        switch stage {
        case .stopSent:
            stage = .stopToSend
        case .startSent:
            stage = .startToSend
        case .stopToSend, .startToSend, .startAnswered:
            break
        }
    }

    /// - the session identity that binds the new session start counter to the xDrip4iOS sensor that was running before the restart, so that the restart is no new sensor
    /// - nil unless the transmitter reports the session start that was sent (within `startCounterTolerance`) for this transmitter and the same active sensor
    func rebinding(clock: DexcomTransmitterTimeRxMessage, transmitterID: String, activeSensorStartDate: Date?, now: Date, tolerance: TimeInterval) -> DexcomSensorSessionIdentity? {
        guard stage == .startSent || stage == .startAnswered,
              self.transmitterID == transmitterID,
              !isExpired(now: now),
              let expectedCounter = self.expectedStartCounter,
              let counter = clock.sensorStartCounter,
              let currentActiveStartDate = activeSensorStartDate,
              abs(currentActiveStartDate.timeIntervalSince(self.activeSensorStartDate)) <= tolerance,
              abs(Int64(counter) - expectedCounter) <= DexcomG6PreemptiveRestart.startCounterTolerance else { return nil }

        return DexcomSensorSessionIdentity(
            transmitterID: transmitterID,
            startCounter: counter,
            lastTransmitterTime: clock.transmitterTime,
            activeSensorStartDate: self.activeSensorStartDate
        )
    }

}

/// UserDefaults state of the preemptive restart. Everything is per transmitter id, nothing goes into backups (see `BackupService`), and the feature is off until the user switches it on
enum DexcomG6PreemptiveRestartStore {

    static let keyPrefix = "dexcomG6PreemptiveRestart."

    private static let recordKey = keyPrefix + "record"

    private static func key(_ name: String, transmitterID: String) -> String {
        return keyPrefix + name + "." + transmitterID
    }

    static func isEnabled(for transmitterID: String, userDefaults: UserDefaults = .standard) -> Bool {
        return userDefaults.bool(forKey: key("enabled", transmitterID: transmitterID))
    }

    static func setEnabled(_ enabled: Bool, for transmitterID: String, userDefaults: UserDefaults = .standard) {
        userDefaults.set(enabled, forKey: key("enabled", transmitterID: transmitterID))
    }

    /// the start is put 3 days back instead of 2 hours, only offered (and used) for firmware that is known to take it
    static func usesExtendedTimeTravel(for transmitterID: String, userDefaults: UserDefaults = .standard) -> Bool {
        return userDefaults.bool(forKey: key("extended", transmitterID: transmitterID))
    }

    static func setUsesExtendedTimeTravel(_ extended: Bool, for transmitterID: String, userDefaults: UserDefaults = .standard) {
        userDefaults.set(extended, forKey: key("extended", transmitterID: transmitterID))
    }

    /// when the latest restart was requested for this transmitter
    static func lastRequest(for transmitterID: String, userDefaults: UserDefaults = .standard) -> Date? {
        return userDefaults.object(forKey: key("lastRequest", transmitterID: transmitterID)) as? Date
    }

    static func setLastRequest(_ date: Date?, for transmitterID: String, userDefaults: UserDefaults = .standard) {
        userDefaults.set(date, forKey: key("lastRequest", transmitterID: transmitterID))
    }

    static func record(userDefaults: UserDefaults = .standard) -> DexcomG6PreemptiveRestartRecord? {
        guard let data = userDefaults.data(forKey: recordKey) else { return nil }
        return try? JSONDecoder().decode(DexcomG6PreemptiveRestartRecord.self, from: data)
    }

    static func save(_ record: DexcomG6PreemptiveRestartRecord, userDefaults: UserDefaults = .standard) {
        userDefaults.set(try? JSONEncoder().encode(record), forKey: recordKey)
    }

    static func clearRecord(userDefaults: UserDefaults = .standard) {
        userDefaults.removeObject(forKey: recordKey)
    }

    /// everything kept for the transmitter, used when the peripheral is deleted so that a transmitter that is added again starts with the feature off
    static func clear(for transmitterID: String, userDefaults: UserDefaults = .standard) {
        for name in ["enabled", "extended", "lastRequest"] {
            userDefaults.removeObject(forKey: key(name, transmitterID: transmitterID))
        }
        if record(userDefaults: userDefaults)?.transmitterID == transmitterID {
            clearRecord(userDefaults: userDefaults)
        }
    }

}
