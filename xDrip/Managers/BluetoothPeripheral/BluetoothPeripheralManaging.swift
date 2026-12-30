import Foundation

/// Operations exposed by BluetoothPeripheralManager to the SwiftUI Bluetooth views.
protocol BluetoothPeripheralManaging: BluetoothTransmitterDelegate {
    
    /// to scan for a new BluetoothPeripheral - callback will be called when a new BluetoothPeripheral is found and connected
    /// - parameters:
    ///     - transmitterId: the identifier or name for device types that require one
    ///     - selectedPeripheralID: the UUID to match when the user selected a nearby heartbeat device
    ///     - dexcomG6BluetoothSlot: the role to use when scanning for a G6 transmitter
    ///     - callBackForScanningResult : to be called with result of startScanning
    ///     - bluetoothTransmitterDelegate : optional
    func startScanningForNewDevice(type: BluetoothPeripheralType, transmitterId: String?, selectedPeripheralID: UUID?, dexcomG6BluetoothSlot: DexcomG6BluetoothSlot, dexcomConfiguration: DexcomAddConfiguration?, libre2Pairing: Libre2NFCSetupPairing?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate?, callBackForScanningResult: ((BluetoothTransmitter.startScanningResult) -> Void)?, callback: @escaping (BluetoothPeripheral) -> Void)
    
    /// stops scanning for new device
    func stopScanningForNewDevice()
    
    /// to know if bluetoothperipheralmanager is currently scanning for a new device
    func isScanning() -> Bool
    
    /// try to connect to the M5Stack
    func connect(to bluetoothPeripheral: BluetoothPeripheral)

    /// Persists whether the app should maintain this peripheral and resets the current
    /// activation's successful-connection marker when the choice changes.
    func setConnectionEnabled(_ enabled: Bool, for bluetoothPeripheral: BluetoothPeripheral)
    
    /// returns the BluetoothTransmitter for the specified bluetoothPeripheral
    /// - parameters:
    ///     - for : the bluetoothPeripheral, for which bluetoothTransmitter should be returned
    ///     - createANewOneIfNecesssary : if there's no instance yet,  then should one be created ?
    func getBluetoothTransmitter(for bluetoothPeripheral: BluetoothPeripheral, createANewOneIfNecesssary: Bool) -> BluetoothTransmitter?

    /// returns the BluetoothPeripheral for the specified BluetoothTransmitter
    /// - parameters:
    ///     - for : the bluetoothTransmitter, for which BluetoothPeripheral should be returned
    /// - returns:
    ///     - bluetoothPeripheral for the transmitter, can be nil (example if called while scanning)
    func getBluetoothPeripheral(for bluetoothTransmitter: BluetoothTransmitter) -> BluetoothPeripheral?
    
    /// deletes the BluetoothPeripheral in coredata, and also the corresponding BluetoothTransmitter if there is one will be deleted
    func deleteBluetoothPeripheral(bluetoothPeripheral: BluetoothPeripheral)
    
    /// - returns: the BluetoothPeripheral's managed by this BluetoothPeripheralManager
    func getBluetoothPeripherals() -> [BluetoothPeripheral]
    
    /// - returns: the BluetoothTransmittersl's managed by this BluetoothPeripheralManager
    func getBluetoothTransmitters() -> [BluetoothTransmitter]
    
    /// bluetoothtransmitter for this bluetoothperiheral will be deleted, as a result this will also disconnect the bluetoothtransmitter
    func setBluetoothTransmitterToNil(forBluetoothPeripheral bluetoothPeripheral: BluetoothPeripheral)
    
    /// bluetoothtransmitter may need pairing, but app is in background. Notification will be sent to user, user will open the app, at that moment initiatePairing will be called
    func initiatePairing()
    
    /// to pass new value off nonFixedSlopeEnabled
    ///
    /// when user changes the nonFixed value in the Bluetooth peripheral detail view, this function will be called
    func receivedNewValue(nonFixedSlopeEnabled: Bool, for bluetoothPeripheral: BluetoothPeripheral)

    /// to pass new value off webOOPEnabled
    ///
    /// when user changes webOOP values in the Bluetooth peripheral detail view, this function will be called
    func receivedNewValue(webOOPEnabled: Bool, for bluetoothPeripheral: BluetoothPeripheral)

    /// Rebuilds the active CGM pipeline when this peripheral's calibration settings change.
    func cgmConfigurationDidChange(for bluetoothPeripheral: BluetoothPeripheral)
    
    /// - returns the currently in use CGMTransmitter, nil if non in use.
    /// - in use means : created, and shouldconnect = true
    func getCGMTransmitter() -> CGMTransmitter?
    
    /// only applicable for Libre transmitters. To request a new reading.
    func requestNewReading()

    // MARK: next sensor (docs/next-sensor.md)

    /// The sensor connected next to the current one, nil when there is none.
    func getNextSensor() -> BluetoothPeripheral?

    /// Whether a sensor of this type could now be connected next to the current one.
    func canUseAsNextSensor(_ type: BluetoothPeripheralType) -> Bool

    /// Connects a saved entry next to the current sensor.
    func useAsNextSensor(_ bluetoothPeripheral: BluetoothPeripheral)

    /// Disconnects the next sensor and drops what it reported.
    func stopUsingNextSensor()

    /// Switches to the next sensor now.
    func switchToNextSensorNow()

    /// Whether the switch happens by itself when the current sensor ends.
    var switchesToNextSensorAutomatically: Bool { get }
    func setSwitchesToNextSensorAutomatically(_ on: Bool)

}


// MARK: - Next sensor

// The next sensor is one that is already worn and connected while the current sensor is still the source of
// glucose. Its readings are kept aside; at the takeover the ones after the current sensor's last reading fill
// the time in between, so the chart and the alarms have no gap (docs/next-sensor.md).
//
// Foundation only below this line: the rules are compiled and tested on their own (see docs/development-notes.md).

/// One reading of the next sensor, kept while the current sensor is still the source.
struct NextSensorReading: Codable, Equatable {
    let timeStamp: Date
    let mgDl: Double
}

/// What is known about the next sensor.
struct NextSensorState: Codable, Equatable {
    /// Bluetooth identifier of its peripheral entry.
    var address: String
    /// When its session started, as the sensor reports it.
    private(set) var startDate: Date?
    /// Newest first, one per moment.
    private(set) var readings: [NextSensorReading] = []
    /// The current sensor said it stopped (a Dexcom session that ended, an expired Libre): the switch no longer
    /// waits for its end date.
    var currentSensorStopped = false

    /// How long readings are kept: what a takeover may have to fill in.
    static let keptFor: TimeInterval = 24 * 60 * 60
    /// A day of one-minute readings with some room.
    static let maximumReadings = 1500
    /// A reading this far ahead of the phone's clock is a clock error.
    static let futureTolerance: TimeInterval = 10 * 60
    /// Two start dates this close are the same session.
    static let sameSessionTolerance: TimeInterval = 5 * 60

    init(address: String, startDate: Date? = nil) {
        self.address = address
        self.startDate = startDate
    }

    var latest: NextSensorReading? { readings.first }

    /// Records the session start. Another start is another session: what was read before it is not its.
    mutating func noteSessionStart(_ date: Date) {
        guard date.timeIntervalSince1970.isFinite else { return }
        if let startDate, abs(startDate.timeIntervalSince(date)) > Self.sameSessionTolerance {
            let earliest = date.addingTimeInterval(-Self.sameSessionTolerance)
            readings.removeAll { $0.timeStamp < earliest }
        }
        startDate = date
    }

    /// For the drivers that report only the sensor's age: the start it gives, counted from the newest reading. A later
    /// start is a new session; an earlier one (a page of history) does not replace a known start.
    mutating func noteSensorAge(_ age: TimeInterval, newestReading: Date) {
        guard age.isFinite, age >= 0 else { return }
        let date = newestReading.addingTimeInterval(-age)
        if let startDate, date.timeIntervalSince(startDate) <= Self.sameSessionTolerance { return }
        noteSessionStart(date)
    }

    /// Adds readings. Readings of the same second replace the earlier ones; only the last day is kept.
    mutating func add(_ new: [NextSensorReading], now: Date) {
        var bySecond: [Int64: NextSensorReading] = [:]
        for reading in readings + new {
            let time = reading.timeStamp.timeIntervalSince1970
            guard time.isFinite, reading.mgDl.isFinite, reading.mgDl > 0,
                  reading.timeStamp >= now.addingTimeInterval(-Self.keptFor),
                  reading.timeStamp <= now.addingTimeInterval(Self.futureTolerance) else { continue }
            bySecond[Int64(time.rounded(.down))] = reading
        }
        readings = Array(bySecond.values.sorted { $0.timeStamp > $1.timeStamp }.prefix(Self.maximumReadings))
    }
}

/// Decides the automatic switch and what the takeover carries over. The switch follows JugglucoNG's
/// SensorHandoverState: at the end of the current sensor's life, once the next one gives readings; a sensor that
/// reads past its end (Dexcom, Libre) stays while it still does, for twelve hours at most.
enum NextSensorPolicy {
    /// A sensor delivers when its newest reading is at most this old.
    static let recentReading: TimeInterval = 15 * 60
    static let maximumGrace: TimeInterval = 12 * 60 * 60
    /// A stored reading and one of the next sensor this close are the same moment.
    static let sameMoment: TimeInterval = 10

    /// The current sensor as the decision sees it.
    struct CurrentSensor: Equatable {
        let startDate: Date
        let lifetimeDays: Double
        /// Dexcom and Libre keep reading for hours after their end.
        let readsPastEnd: Bool
        let lastReadingDate: Date?

        var endDate: Date? {
            lifetimeDays.isFinite && lifetimeDays > 0 ? startDate.addingTimeInterval(lifetimeDays * 24 * 60 * 60) : nil
        }
    }

    static func shouldSwitch(current: CurrentSensor?, next: NextSensorState, nextLifetimeDays: Double?, now: Date) -> Bool {
        if !next.currentSensorStopped {
            // the end has to be known, an unknown one never switches
            guard let current, let end = current.endDate, now >= end else { return false }
            if current.readsPastEnd, now < end.addingTimeInterval(maximumGrace), isRecent(current.lastReadingDate, now: now) {
                return false
            }
        }
        // without a reading of the next sensor the switch would open the gap it is meant to close
        guard isRecent(next.latest?.timeStamp, now: now) else { return false }
        if let start = next.startDate, let nextLifetimeDays, nextLifetimeDays > 0,
           now >= start.addingTimeInterval(nextLifetimeDays * 24 * 60 * 60) {
            return false
        }
        return true
    }

    private static func isRecent(_ date: Date?, now: Date) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) <= recentReading
    }

    /// The next sensor's readings that fill the time after the last stored reading, newest first.
    static func readingsToCarryOver(_ next: NextSensorState, after lastStored: Date?) -> [NextSensorReading] {
        guard let lastStored else { return next.readings }
        return next.readings.filter { $0.timeStamp > lastStored.addingTimeInterval(sameMoment) }
    }

    /// When the next sensor's session starts: what it said, else its oldest kept reading, else now.
    static func sessionStart(of next: NextSensorState, now: Date) -> (date: Date, isReported: Bool) {
        if let startDate = next.startDate { return (startDate, true) }
        return (next.readings.last?.timeStamp ?? now, false)
    }
}

/// The session a takeover started, so that the driver announcing it again does not restart it.
struct NextSensorTakeover: Codable, Equatable {
    var startDate: Date
    var startWasReported: Bool

    enum Announcement: Equatable {
        /// Not the taken over session: handle it as usual.
        case newSession
        /// The same session again: nothing to do.
        case sameSession
        /// The start was a guess: correct the date, keep the session.
        case correctStart(Date)
    }

    func announcement(of reported: Date, activeSensorStart: Date?) -> Announcement {
        guard let activeSensorStart, abs(activeSensorStart.timeIntervalSince(startDate)) < 1 else { return .newSession }
        if abs(reported.timeIntervalSince(startDate)) <= NextSensorState.sameSessionTolerance { return .sameSession }
        return !startWasReported && reported < startDate ? .correctStart(reported) : .newSession
    }
}

/// Keeps the next sensor across launches, one at a time: a file in Application Support and two settings.
/// Safe to use from the Bluetooth queue.
final class NextSensorStore {
    static let shared = NextSensorStore(
        fileURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("next-sensor.json"),
        defaults: .standard
    )

    static let autoSwitchKey = "nextSensorAutoSwitch"
    static let takeoverKey = "nextSensorTakeover"

    private let fileURL: URL?
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cache: NextSensorState?
    private var isLoaded = false

    init(fileURL: URL?, defaults: UserDefaults) {
        self.fileURL = fileURL
        self.defaults = defaults
    }

    var state: NextSensorState? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// The automatic switch at the end of the current sensor, off until the person turns it on (as in JugglucoNG).
    var switchesAutomatically: Bool {
        get { defaults.bool(forKey: Self.autoSwitchKey) }
        set { defaults.set(newValue, forKey: Self.autoSwitchKey) }
    }

    var takeover: NextSensorTakeover? {
        get { defaults.data(forKey: Self.takeoverKey).flatMap { try? JSONDecoder().decode(NextSensorTakeover.self, from: $0) } }
        set {
            if let data = newValue.flatMap({ try? JSONEncoder().encode($0) }) {
                defaults.set(data, forKey: Self.takeoverKey)
            } else {
                defaults.removeObject(forKey: Self.takeoverKey)
            }
        }
    }

    func save(_ state: NextSensorState) {
        lock.lock()
        defer { lock.unlock() }
        saveLocked(state)
    }

    /// Changes the stored state; does nothing without a next sensor.
    func update(_ change: (inout NextSensorState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard var state = loadLocked() else { return }
        change(&state)
        saveLocked(state)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        cache = nil
        isLoaded = true
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func loadLocked() -> NextSensorState? {
        if !isLoaded {
            isLoaded = true
            cache = fileURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(NextSensorState.self, from: $0) }
        }
        return cache
    }

    private func saveLocked(_ state: NextSensorState) {
        cache = state
        isLoaded = true
        guard let fileURL, let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
