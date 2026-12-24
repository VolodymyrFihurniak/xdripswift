//
//  CareSensAirSession.swift
//  xdrip
//
//  The part of the CareSens Air driver that needs neither a radio nor the calibration engine's code: the record
//  session (cursor, duplicates, gaps, the legacy batch clock), the journal that makes the calibration
//  restartable, the per-device state and the connection policies. Ported from JugglucoNG `CareSensAirSession` /
//  `CareSensAirJournal` (GPL-3.0, see THIRD_PARTY_NOTICES.md); the journal's file format is the fork's own.
//
//  Why a journal at all: the calibration engine (JugglucoNG's open Kotlin engine) is a pure function of its
//  state and the records it has seen, and its state is not something the fork persists. Every raw record the
//  transmitter delivers is therefore appended to a file; after a restart the records are replayed through a
//  fresh engine, which reaches exactly the state it had. The transmitter keeps only a few days of records, so
//  without the journal a restart would lose the history the engine needs.
//
//  Never compiled here and never tried on a real sensor.
//

import CryptoKit
import Foundation

// MARK: - engine boundary

/// What the engine says about one raw record.
struct CareSensAirOutput: Equatable {
    /// The final sequence number (the raw one plus the records the engine filled in).
    let sequence: Int
    let timestampSeconds: Int64
    let glucoseMgdl: Double
    /// mg/dL per minute; 100 when the engine has no trend.
    let rate: Double
    let error: Int
    /// 0 normal, 2 rejected record, 4 trend-withholding delay.
    let stage: Int
    /// The six smoothed history values the engine rewrites (JugglucoNG stores them; the fork does not rewrite
    /// readings it already delivered, so these are informational).
    let historySequences: [Int]
    let historyMgdl: [Double]
    let exact: Bool
    /// The glucose may be shown (JugglucoNG `CareSensAirOutput.usable` and the sequence and clock checks of its session).
    let usable: Bool
}

/// The calibration engine as the session sees it. The stand-in in the tests counts records; the real one is
/// `CareSensAirKotlinEngine`.
protocol CareSensAirEngine: AnyObject {
    func process(sequence: Int, timestampSeconds: Int64, samples: [Int], temperatureCelsius: Double) throws -> CareSensAirOutput
}

// MARK: - journal

/// Append-only file of every raw record, plus the factory block the engine opens from. Two files in one
/// directory per sensor: `config.v1` (magic, sensor start, 446-byte factory block, CRC-32) and `records.v1`
/// (magic, then 96-byte entries: the 84-byte frame, received time, record time, CRC-32 of the first 92 bytes).
final class CareSensAirJournal {

    struct Config: Equatable {
        let packed: [UInt8]
        let startSeconds: Int64
    }

    struct Entry {
        let frame: [UInt8]
        let receivedSeconds: Int64
        let timestampSeconds: Int64
        let record: CareSensAirProtocol.RawRecord
        var hasSensorTimestamp: Bool { return record.sensorTimestampSeconds >= careSensAirLegacyClockSentinel }
    }

    struct CorruptJournal: Error, Equatable {
        let reason: String
    }

    static let configFileName = "config.v1"
    static let recordsFileName = "records.v1"
    static let headerBytes = 4
    static let entryBytes = 96

    private static let configMagic: [UInt8] = Array("CAC1".utf8)
    private static let recordsMagic: [UInt8] = Array("CAR1".utf8)
    private static let configBytes = 4 + 8 + CareSensAirFactoryConfig.packedBytes + 4

    let directory: URL
    /// Where the next entry goes: the end of the last verified entry. Nil until a replay or a save established it.
    private var validLength: UInt64?

    init(directory: URL) {
        self.directory = directory
    }

    private var configURL: URL { return directory.appendingPathComponent(Self.configFileName) }
    private var recordsURL: URL { return directory.appendingPathComponent(Self.recordsFileName) }

    /// Starts a journal for a sensor: writes the configuration and an empty record file.
    func saveConfig(_ config: Config) throws {
        guard config.packed.count == CareSensAirFactoryConfig.packedBytes else { throw CorruptJournal(reason: "factory block size") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var bytes = Self.configMagic
        for k in 0..<8 {
            bytes.append(UInt8((config.startSeconds >> (8 * Int64(k))) & 0xFF))
        }
        bytes += config.packed
        let crc = CareSensAirChecksum.crc32(bytes)
        for k in 0..<4 {
            bytes.append(UInt8((crc >> (8 * UInt32(k))) & 0xFF))
        }
        try Data(bytes).write(to: configURL, options: .atomic)
        if !FileManager.default.fileExists(atPath: recordsURL.path) {
            try Data(Self.recordsMagic).write(to: recordsURL, options: .atomic)
            validLength = UInt64(Self.headerBytes)
        }
    }

    /// Nil when there is no saved session; throws `CorruptJournal` for a file that is damaged.
    func loadConfig() throws -> Config? {
        guard FileManager.default.fileExists(atPath: configURL.path) else { return nil }
        let bytes = [UInt8](try Data(contentsOf: configURL))
        guard bytes.count == Self.configBytes, Array(bytes.prefix(4)) == Self.configMagic else { throw CorruptJournal(reason: "configuration header") }
        let body = Array(bytes.prefix(bytes.count - 4))
        let stored = (0..<4).reduce(UInt32(0)) { $0 | (UInt32(bytes[bytes.count - 4 + $1]) << (8 * UInt32($1))) }
        guard CareSensAirChecksum.crc32(body) == stored else { throw CorruptJournal(reason: "configuration checksum") }
        let start = (0..<8).reduce(Int64(0)) { $0 | (Int64(bytes[4 + $1]) << (8 * Int64($1))) }
        return Config(packed: Array(bytes[12..<12 + CareSensAirFactoryConfig.packedBytes]), startSeconds: start)
    }

    /// Hands every verified entry to `body` in file order. A torn last entry (a partial write, or a last entry
    /// whose checksum is wrong) is ignored and overwritten by the next append; damage anywhere else, or records
    /// that do not rise in sequence, throw `CorruptJournal`.
    func replay(_ body: (Entry) throws -> Void) throws {
        guard FileManager.default.fileExists(atPath: recordsURL.path) else {
            validLength = nil
            return
        }
        let bytes = [UInt8](try Data(contentsOf: recordsURL))
        guard bytes.count >= Self.headerBytes, Array(bytes.prefix(Self.headerBytes)) == Self.recordsMagic else {
            throw CorruptJournal(reason: "records header")
        }
        var offset = Self.headerBytes
        var previousSequence: Int64 = 0
        while offset + Self.entryBytes <= bytes.count {
            let chunk = Array(bytes[offset..<offset + Self.entryBytes])
            let stored = (0..<4).reduce(UInt32(0)) { $0 | (UInt32(chunk[92 + $1]) << (8 * UInt32($1))) }
            if CareSensAirChecksum.crc32(Array(chunk.prefix(92))) != stored {
                if offset + Self.entryBytes == bytes.count { break }
                throw CorruptJournal(reason: "entry checksum at \(offset)")
            }
            let frame = Array(chunk.prefix(CareSensAirProtocol.recordBytes))
            guard let record = CareSensAirProtocol.parseRecord(frame), record.sequence > previousSequence else {
                throw CorruptJournal(reason: "entry content at \(offset)")
            }
            previousSequence = record.sequence
            try body(Entry(frame: frame, receivedSeconds: CareSensAirBytes.u32(chunk, 84), timestampSeconds: CareSensAirBytes.u32(chunk, 88), record: record))
            offset += Self.entryBytes
        }
        validLength = UInt64(offset)
    }

    func append(_ entry: Entry) throws {
        if validLength == nil {
            try replay { _ in }
        }
        guard let length = validLength else { throw CorruptJournal(reason: "no record file") }
        var chunk = entry.frame
        for value in [entry.receivedSeconds, entry.timestampSeconds] {
            for k in 0..<4 {
                chunk.append(UInt8((value >> (8 * Int64(k))) & 0xFF))
            }
        }
        let crc = CareSensAirChecksum.crc32(chunk)
        for k in 0..<4 {
            chunk.append(UInt8((crc >> (8 * UInt32(k))) & 0xFF))
        }
        let handle = try FileHandle(forWritingTo: recordsURL)
        defer { try? handle.close() }
        try handle.truncate(atOffset: length)
        try handle.seek(toOffset: length)
        try handle.write(contentsOf: Data(chunk))
        validLength = length + UInt64(Self.entryBytes)
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
        validLength = nil
    }

    /// Application Support/caresens-air/<SHA-256 of the transmitter serial>, so a sensor keeps its journal when its
    /// Bluetooth peripheral is added again.
    static func defaultDirectory(forSerial serial: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let digest = SHA256.hash(data: Data(serial.utf8)).map { String(format: "%02x", $0) }.joined()
        return base.appendingPathComponent("caresens-air", isDirectory: true).appendingPathComponent(digest, isDirectory: true)
    }
}

// MARK: - session

final class CareSensAirSession {

    /// The engine threw: the record is not journaled, and the caller drops this session (its engine may have
    /// advanced), so the next connection rebuilds it from the journal.
    struct CalculationFailure: Error {
        let underlying: Error
    }

    struct Computed: Equatable {
        let output: CareSensAirOutput
        let hasSensorTime: Bool
        let receivedSeconds: Int64
    }

    enum Arrival: Equatable {
        case duplicate
        case gap
        case invalid
        /// `nil` when the record gave no usable value (a transmitter error, or the engine said unusable).
        case accepted(Computed?)
    }

    private let journal: CareSensAirJournal
    let config: CareSensAirJournal.Config
    private let engine: CareSensAirEngine

    private(set) var cursor = 0
    private(set) var replayTail: Computed?
    private(set) var lastSensorTimestamp: Int64 = 0
    private(set) var lastMeasurementSeconds: Int64?
    private(set) var firstMissingRange: ClosedRange<Int>?
    private var recovered = false

    init(journal: CareSensAirJournal, config: CareSensAirJournal.Config, engine: CareSensAirEngine) {
        self.journal = journal
        self.config = config
        self.engine = engine
    }

    /// Replays the journal through the engine and returns the readings it produced, oldest first. Throws
    /// `CorruptJournal` for a damaged journal and `CalculationFailure` when the engine fails.
    func recover() throws -> [Computed] {
        guard !recovered, cursor == 0 else { return [] }
        var results = [Computed]()
        try journal.replay { entry in
            replayTail = try compute(entry)
            if let computed = replayTail { results.append(computed) }
            advance(entry)
        }
        recovered = true
        return results
    }

    /// One record frame from the transmitter. `batchCount`/`batchIndex` are the C4 count and the position in the
    /// batch (for the legacy clock); `allowGap` accepts a record ahead of the cursor (the missing ones are given up).
    func receive(frame: [UInt8], now: Int64, batchCount: Int = 0, batchIndex: Int = 0, allowGap: Bool = false) throws -> Arrival {
        guard let record = CareSensAirProtocol.parseRecord(frame) else { return .invalid }
        guard record.sequence >= 1, record.sequence <= Int64(CareSensAirFactoryConfig.maxSequence) else { return .invalid }
        if record.sequence <= Int64(cursor) { return .duplicate }
        if record.sequence != Int64(cursor) + 1 && !allowGap { return .gap }

        let timestamp = CareSensAirRecordClock.timestamp(sensorSeconds: record.sensorTimestampSeconds, now: now,
                                                         batchCount: batchCount, batchIndex: batchIndex)
        let entry = CareSensAirJournal.Entry(frame: Array(frame.prefix(CareSensAirProtocol.recordBytes)), receivedSeconds: now,
                                             timestampSeconds: timestamp, record: record)
        // An engine failure must not leave a poison record in the journal: compute first, append second.
        let computed = try compute(entry)
        try journal.append(entry)
        advance(entry)
        return .accepted(computed)
    }

    private func advance(_ entry: CareSensAirJournal.Entry) {
        let sequence = Int(entry.record.sequence)
        if firstMissingRange == nil && sequence > cursor + 1 {
            firstMissingRange = (cursor + 1)...(sequence - 1)
        }
        cursor = sequence
        lastMeasurementSeconds = entry.timestampSeconds
    }

    private func compute(_ entry: CareSensAirJournal.Entry) throws -> Computed? {
        let record = entry.record
        if entry.hasSensorTimestamp { lastSensorTimestamp = record.sensorTimestampSeconds }
        // The native Air code never feeds a transmitter error packet into the algorithm.
        if record.deviceError != 0 { return nil }
        let output: CareSensAirOutput
        do {
            output = try engine.process(sequence: Int(record.sequence), timestampSeconds: entry.timestampSeconds,
                                        samples: record.samples, temperatureCelsius: record.temperatureCelsius)
        } catch {
            throw CalculationFailure(underlying: error)
        }
        guard output.usable else { return nil }
        return Computed(output: output, hasSensorTime: entry.hasSensorTimestamp, receivedSeconds: entry.receivedSeconds)
    }
}

// MARK: - connection policy

enum CareSensAirPolicy {

    /// JugglucoNG `GAP_ATTEMPTS`: a record gap is retried from the last received sequence once, the second time it
    /// is given up.
    static let gapAttempts = 2
    /// JugglucoNG `EMPTY_RESPONSE_OVERDUE_SECONDS` and `MAX_EARLIER_RECORDS`.
    static let emptyResponseOverdueSeconds: Int64 = 310
    static let maxEarlierRecords = 2
    /// The backoff after a failed link stops growing at the fifth step.
    static let maxFailureBackoffSteps = 5

    /// JugglucoNG `reconnectAfterFailure`: 5, 10, 20, 40, 80 seconds.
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

    /// Where to start asking for records: the cursor minus `earlier` (a wire retry only, the session still rejects
    /// consumed sequences).
    static func requestCursor(sessionCursor: Int, earlier: Int) -> Int {
        return max(sessionCursor - earlier, 0)
    }

    /// After a batch that brought nothing although a record is overdue, ask from one record earlier, up to two.
    static func nextEarlierRequest(current: Int, cursor: Int, lastMeasurementSeconds: Int64?, now: Int64,
                                   askedCount: Bool, batchCount: Int, acceptedRecord: Bool, newerClockOnOldSequence: Bool) -> Int {
        guard askedCount, batchCount == 0, !acceptedRecord, !newerClockOnOldSequence,
              let last = lastMeasurementSeconds, now - last > emptyResponseOverdueSeconds else { return current }
        return max(current, min(current + 1, cursor, maxEarlierRecords))
    }
}

// MARK: - persisted device state

enum CareSensAirLinkProblem: String, Codable {
    case linkLost
    case notACareSensAir
    case serialUnreadable
    case registrationRefused
    case pairingNotCompleted
    case authenticationFailed
    case transmitterEnded
    case transmitterReset
    case factoryTransfer
    case timedOut
    case writeFailed
    case calculationFailed
    case storageFailed
    case recordGap
    case sequenceMayHaveReset
}

/// Everything the driver learns about one transmitter, kept per Bluetooth address in UserDefaults so the device
/// screen can show it without a connection. The calibration journal is separate (files). No secret is stored:
/// the PIN is typed into the system's pairing dialog and the authentication key is a constant of the protocol.
struct CareSensAirDeviceState: Codable, Equatable {
    var advertisedName: String?
    /// The 12-character transmitter serial read from the device.
    var serial: String?
    var firmware: String?
    var sensorId: String?
    var lot: String?
    var expiry: String?
    /// The registration of this phone was accepted (JugglucoNG `registered` file).
    var registered = false
    /// The transmitter refused a registration with a status 1...127 (it belongs to another app instance).
    var registrationRefused = false
    /// The sensor session start in unix seconds (0 = unknown), as announced to xDrip.
    var sensorStartSeconds: Int64 = 0
    var announcedStartSeconds: Int64 = 0
    /// The highest final sequence number handed to xDrip, so a restart does not deliver the journal again.
    var deliveredSequence = 0
    var lastReadingDate: Date?
    var lastReadingMgdl: Double?
    var batteryRaw: Int?
    var lastConnectDate: Date?
    var problem: CareSensAirLinkProblem?
    var problemDate: Date?
    /// Set when records were given up (JugglucoNG `incompleteHistoryMessage`): the first missing sequence numbers.
    var missingFrom: Int?
    var missingTo: Int?
}

enum CareSensAirDeviceStore {
    private static let keyPrefix = "caresensair.deviceState."
    private static let lock = NSLock()

    static func load(address: String) -> CareSensAirDeviceState {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(address: address)
    }

    @discardableResult
    static func update(address: String, _ change: (inout CareSensAirDeviceState) -> Void) -> CareSensAirDeviceState {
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

    private static func loadUnlocked(address: String) -> CareSensAirDeviceState {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + address),
              let state = try? JSONDecoder().decode(CareSensAirDeviceState.self, from: data) else {
            return CareSensAirDeviceState()
        }
        return state
    }
}
