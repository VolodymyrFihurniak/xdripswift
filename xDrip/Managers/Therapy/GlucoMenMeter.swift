//
//  GlucoMenMeter.swift
//  xdrip
//
//  GlucoMen NFC glucose meters. A Swift port of the `glucosemeter/glucomen` package of xDrip+
//  (NightscoutFoundation/xDrip, written by JamOrHam, GPL-3.0; see THIRD_PARTY_NOTICES.md and
//  docs/glucomen.md). Uncompiled and never tried on a real meter or an iPhone.
//
//  The meter is an ISO 15693 tag (an ST25DV chip with a fixed memory map). xDrip+ reads it with raw
//  "extended read multiple blocks" requests; the pure parts here (device identification, request
//  bytes, serial / index / record blocks, the walk over the records) follow it line by line, and the
//  CoreNFC session at the end is the only part that has to differ on iOS: a scan starts when the
//  person taps the button and holds the phone to the meter, Android's tag-discovered intent has no
//  counterpart.
//

import CoreData
import Foundation
import OSLog
import SwiftUI
#if canImport(CoreNFC)
import CoreNFC
#endif

// MARK: - Device

/// xDrip+ `Identify`, `BaseDevice` and `Aero2kDevice`: how a tag is recognised and where its data is.
/// Every offset and size is counted in blocks of four bytes (the command reads blocks, not bytes).
enum GlucoMenDevice: Equatable {
    /// GlucoMen Aero 2K: ISO 15693 tag by ST (manufacturer code 0x02), product code 0x26.
    case aero2K

    static let bytesPerBlock = 4
    static let serialBlock = 6
    static let serialBlockCount = 2
    static let indexBlock = 8
    static let indexBlockCount = 1
    static let glucoseStartBlock = 209
    static let glucoseRecordBlockCount = 2
    static let ketoneStartBlock = 9
    static let ketoneRecordBlockCount = 2

    /// Ketone records start at block 9 and glucose records at block 209, two blocks each, so at most
    /// 100 ketone records fit before the glucose area. xDrip+ does not bound it; a count above this
    /// can only be garbage, and would read glucose records as ketones.
    static let maxKetoneRecords = (glucoseStartBlock - ketoneStartBlock) / ketoneRecordBlockCount

    /// xDrip+ `Identify.getDevice`: the identifier is eight bytes with the ISO 15693 prefix 0xE0 in the
    /// last one, then the manufacturer (0x02 ST) and the product code (0x26), the least significant
    /// byte first, which is how both Android's `Tag.getId()` and CoreNFC's `identifier` give it. The
    /// opposite order is accepted too, so a wrong guess about the platform cannot hide a meter.
    static func identify(uid: [UInt8]) -> GlucoMenDevice? {
        func isAero2K(_ id: [UInt8]) -> Bool {
            id.count == 8 && id[7] == 0xE0 && id[6] == 0x02 && id[5] == 0x26
        }
        return isAero2K(uid) || isAero2K(Array(uid.reversed())) ? .aero2K : nil
    }

    func glucoseRecordBlock(_ index: Int) -> Int { Self.glucoseStartBlock + index * Self.glucoseRecordBlockCount }
    func ketoneRecordBlock(_ index: Int) -> Int { Self.ketoneStartBlock + index * Self.ketoneRecordBlockCount }
}

// MARK: - Request

/// xDrip+ `T5StRead`: the request that reads blocks. ISO 15693-3 / NFC Forum Type 5 command 0x33,
/// "extended read multiple blocks", sent with only the high data rate flag (0x02), without the UID.
enum GlucoMenCommand {
    static let requestFlags: UInt8 = 0x02
    static let extendedReadMultipleBlocks: UInt8 = 0x33

    /// The two parameters: the first block (two bytes, least significant first) and the number of
    /// blocks minus one (the same).
    static func readParameters(block: Int, count: Int) -> [UInt8] {
        let first = block & 0xFFFF
        let last = max(0, count - 1) & 0xFFFF
        return [UInt8(first & 0xFF), UInt8(first >> 8), UInt8(last & 0xFF), UInt8(last >> 8)]
    }

    /// The whole frame as xDrip+ sends it: flags, command code, parameters.
    static func readRequest(block: Int, count: Int) -> [UInt8] {
        [requestFlags, extendedReadMultipleBlocks] + readParameters(block: block, count: count)
    }
}

// MARK: - Blocks

/// xDrip+ `SerialBlock`: the serial number as ASCII, stored backwards and padded with zeros.
/// `bytes` are the data bytes the read returned (eight for two blocks), without the response flags.
enum GlucoMenSerial {
    static func parse(_ bytes: [UInt8]) -> String? {
        guard bytes.count >= 4 else { return nil }
        let text = String(decoding: Array(bytes.reversed()), as: UTF8.self).filter { $0 != "\u{0}" }
        return text.count > 4 ? text : nil
    }
}

/// xDrip+ `IndexBlock`: how many records the meter holds. Four data bytes: the number of glucose
/// records (two bytes, most significant first, as xDrip+ reads them), the number of ketone records
/// and a memory state byte.
struct GlucoMenIndex: Equatable {
    let glucoseRecords: Int
    let ketoneRecords: Int
    let memoryState: Int

    static func parse(_ bytes: [UInt8]) -> GlucoMenIndex? {
        guard bytes.count == GlucoMenDevice.indexBlockCount * GlucoMenDevice.bytesPerBlock else { return nil }
        return GlucoMenIndex(glucoseRecords: Int(bytes[0]) << 8 | Int(bytes[1]), ketoneRecords: Int(bytes[2]), memoryState: Int(bytes[3]))
    }

    /// A full memory wraps around, so a record already known does not mean the older ones are known too.
    var glucoseMemoryFull: Bool { (memoryState & 0x0A) != 0 }
    var ketoneMemoryFull: Bool { (memoryState & 0xA0) != 0 }
}

/// xDrip+ `RecordBlock`: one glucose or ketone result, eight data bytes.
///
///     d0      bit 7 = the meter shows mg/dL, bit 6 = control solution, bits 0-5 = year - 2000
///     d1      bits 4-7 = month (the low nibble is flags xDrip+ does not decode)
///     d2 d3   little-endian 16 bits: day (bits 0-4), hour (bits 5-9), minute (bits 10-15)
///     d4 d5   unknown
///     d6      value in tenths of mmol/L
///     d7      check digit: (d0 + d1 + d2 + d3 + 10 * d4 + d5 + d6) & 0xFF
struct GlucoMenRecord: Equatable {
    static let byteCount = GlucoMenDevice.glucoseRecordBlockCount * GlucoMenDevice.bytesPerBlock

    let mgdl: Bool
    let control: Bool
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let mmol: Double
    let checkDigit: Int
    let computedCheckDigit: Int

    static func parse(_ bytes: [UInt8]) -> GlucoMenRecord? {
        guard bytes.count == byteCount else { return nil }
        let d = bytes.map { Int($0) }
        let word = d[2] | (d[3] << 8)
        var computed = 0
        for index in 0..<7 { computed += d[index] * (index == 4 ? 10 : 1) }
        return GlucoMenRecord(mgdl: (d[0] & 0x80) != 0, control: (d[0] & 0x40) != 0, year: 2000 + (d[0] & 0x3F),
                              month: (d[1] >> 4) & 0x0F, day: word & 0x1F, hour: (word >> 5) & 0x1F, minute: (word >> 10) & 0x3F,
                              mmol: Double(d[6]) / 10, checkDigit: d[7], computedCheckDigit: computed & 0xFF)
    }

    var isOkay: Bool {
        computedCheckDigit == checkDigit && month > 0 && month < 13 && day > 0 && day < 32 && hour < 24 && minute < 60 && mmol > 0
    }

    var isUsableGlucose: Bool { isOkay && !control && year > 2021 && mmol > 1.0 && mmol < 31 }
    var isUsableKetone: Bool { isOkay && !control && year > 2021 && mmol < 31 }

    /// mg/dL to two decimals, with the conversion factor the fork's Bluetooth meters use (xDrip+ uses
    /// 18.01559; the two differ by less than 0.02 %). `%.2f` rounds the exact binary value, as xDrip+'s
    /// `BigDecimal(value).setScale(2, HALF_UP)` does: checked equal for all 256 possible value bytes.
    var mgDl: Double {
        let converted = mmol * GlucoseMeterGATT.mgDlPerMmol
        return Double(String(format: "%.2f", converted)) ?? converted
    }

    /// The meter keeps no time zone: its clock is read as the phone's local time, as xDrip+ does.
    func date(calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0))
    }
}

// MARK: - What is already logged

/// The BG checks and notes already in the treatments, so that reading can stop at the first result
/// that is already known (xDrip+ asks `BloodTest.create` / `Treatments.create_note` the same).
struct GlucoMenExisting: Equatable {
    struct Glucose: Equatable {
        let date: Date
        let mgDl: Double
    }

    struct Note: Equatable {
        let date: Date
        let text: String
    }

    var glucose: [Glucose] = []
    var notes: [Note] = []
}

/// One result that is new to this phone.
struct GlucoMenReading: Equatable {
    let date: Date
    let mmol: Double
    let mgDl: Double

    /// The note a ketone result becomes. xDrip+ writes "Ketone " and the value in the user's unit; the
    /// Aero 2K measures mmol/L, so the unit is written out and does not depend on the display unit.
    var ketoneNote: String {
        "Ketone " + String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), mmol) + " mmol/L"
    }
}

// MARK: - Walk

/// xDrip+ `ProcessingThread`, one kind of result at a time: the records come newest first, each
/// usable one is new or already known, and reading stops at the first known one unless the memory is
/// full (a full memory wraps, so order tells nothing) or the record is older than a month.
///
/// Differences from xDrip+, both on purpose: a glucose result more than ten minutes in the future is
/// skipped and reading goes on (xDrip+ takes the refusal of `BloodTest.create` for "already known" and
/// stops, so one wrong meter clock would hide every older result), and results come from a snapshot of
/// the treatments taken before the scan.
struct GlucoMenWalk {
    enum Kind { case glucose, ketone }

    static let monthSeconds: TimeInterval = 30 * 24 * 60 * 60
    /// `BloodTest.create` moves a timestamp up to ten minutes ahead to now and refuses a later one.
    static let futureAllowance: TimeInterval = 10 * 60

    let kind: Kind
    let memoryFull: Bool
    let now: Date
    let existing: GlucoMenExisting
    let calendar: Calendar
    private(set) var fresh: [GlucoMenReading] = []
    /// Usable results that show mg/dL: how those are stored is not known, so they are not read.
    private(set) var unsupportedUnits = 0
    private(set) var skippedFuture = 0

    init(kind: Kind, memoryFull: Bool, now: Date, existing: GlucoMenExisting, calendar: Calendar) {
        self.kind = kind
        self.memoryFull = memoryFull
        self.now = now
        self.existing = existing
        self.calendar = calendar
    }

    /// Takes the next record. Returns whether reading should go on.
    mutating func offer(_ record: GlucoMenRecord) -> Bool {
        guard kind == .glucose ? record.isUsableGlucose : record.isUsableKetone else { return true }
        guard !record.mgdl else {
            unsupportedUnits += 1
            return true
        }
        guard let recordDate = record.date(calendar: calendar) else { return true }
        let age = now.timeIntervalSince(recordDate)
        guard age < Self.monthSeconds else { return memoryFull }

        switch kind {
        case .glucose:
            guard age > -Self.futureAllowance else {
                skippedFuture += 1
                return true
            }
            let reading = GlucoMenReading(date: min(recordDate, now), mmol: record.mmol, mgDl: record.mgDl)
            if isKnownGlucose(reading) { return memoryFull }
            fresh.append(reading)
        case .ketone:
            guard age > 0 else {
                skippedFuture += 1
                return true
            }
            let reading = GlucoMenReading(date: recordDate, mmol: record.mmol, mgDl: record.mgDl)
            if isKnownKetone(reading) { return memoryFull }
            fresh.append(reading)
        }
        return true
    }

    /// The fork's rule for a repeated BG check (`GlucoseMeterImport.newRecords`): within a minute and
    /// within 1 mg/dL.
    private func isKnownGlucose(_ reading: GlucoMenReading) -> Bool {
        func same(_ date: Date, _ mgDl: Double) -> Bool {
            abs(date.timeIntervalSince(reading.date)) <= 60 && abs(mgDl - reading.mgDl) < 1
        }
        return existing.glucose.contains { same($0.date, $0.mgDl) } || fresh.contains { same($0.date, $0.mgDl) }
    }

    private func isKnownKetone(_ reading: GlucoMenReading) -> Bool {
        let text = reading.ketoneNote
        return existing.notes.contains { $0.text == text && abs($0.date.timeIntervalSince(reading.date)) <= 60 }
            || fresh.contains { $0.ketoneNote == text && abs($0.date.timeIntervalSince(reading.date)) <= 60 }
    }
}

// MARK: - Reader

/// Reads blocks from the meter. The CoreNFC tag is one implementation, the tests use a simulated meter.
protocol GlucoMenBlockSource {
    /// `count` blocks from block `block`, one array of `count * 4` bytes.
    func readBlocks(first block: Int, count: Int) async throws -> [UInt8]
}

enum GlucoMenProblem: Error, Equatable {
    /// The serial number block could not be read or is not a serial number.
    case serial
    /// The index block could not be read.
    case index
}

/// What one scan found.
struct GlucoMenReadout: Equatable {
    let serial: String
    let index: GlucoMenIndex
    /// New to this phone, newest first.
    var glucose: [GlucoMenReading]
    var ketones: [GlucoMenReading]
    var unsupportedUnits: Int
    var skippedFuture: Int
    var recordsRead: Int
    /// False when a read failed or the time ran out after the first records: older results may be missing.
    var complete: Bool
}

/// xDrip+ `GlucoMenNfc.scan`: serial, index, glucose records, ketone records, in that order; a failed
/// step ends the scan, and what was read before it is kept (xDrip+ has already logged it by then).
struct GlucoMenReader {
    /// An NFC reader session ends after 60 seconds; stop before it does so what was read can be saved.
    static let defaultBudget: TimeInterval = 50
    static let attemptsPerRead = 3

    let device: GlucoMenDevice
    var includeKetones = true
    var existing = GlucoMenExisting()
    var calendar = Calendar.current
    var budget = GlucoMenReader.defaultBudget
    var retryDelay: TimeInterval = 0.1
    var now: () -> Date = { Date() }
    var log: (String) -> Void = { _ in }

    init(device: GlucoMenDevice) {
        self.device = device
    }

    func run(source: GlucoMenBlockSource) async -> Result<GlucoMenReadout, GlucoMenProblem> {
        let start = now()
        let deadline = start.addingTimeInterval(budget)

        guard let serialBytes = await read(source, block: GlucoMenDevice.serialBlock, count: GlucoMenDevice.serialBlockCount),
              let serial = GlucoMenSerial.parse(serialBytes) else { return .failure(.serial) }
        log("serial \(serial)")
        guard let indexBytes = await read(source, block: GlucoMenDevice.indexBlock, count: GlucoMenDevice.indexBlockCount),
              let index = GlucoMenIndex.parse(indexBytes) else { return .failure(.index) }
        log("index: \(index.glucoseRecords) glucose, \(index.ketoneRecords) ketone, memory state \(index.memoryState)")

        var readout = GlucoMenReadout(serial: serial, index: index, glucose: [], ketones: [], unsupportedUnits: 0,
                                      skippedFuture: 0, recordsRead: 0, complete: true)

        var glucoseWalk = GlucoMenWalk(kind: .glucose, memoryFull: index.glucoseMemoryFull, now: start, existing: existing, calendar: calendar)
        let glucoseRun = await records(&glucoseWalk, source: source, count: index.glucoseRecords, deadline: deadline,
                                       first: device.glucoseRecordBlock, blocksPerRecord: GlucoMenDevice.glucoseRecordBlockCount)
        readout.complete = glucoseRun.complete
        readout.recordsRead += glucoseRun.read
        readout.glucose = glucoseWalk.fresh
        readout.unsupportedUnits += glucoseWalk.unsupportedUnits
        readout.skippedFuture += glucoseWalk.skippedFuture

        if readout.complete && includeKetones {
            var ketoneWalk = GlucoMenWalk(kind: .ketone, memoryFull: index.ketoneMemoryFull, now: start, existing: existing, calendar: calendar)
            let ketoneRun = await records(&ketoneWalk, source: source, count: min(index.ketoneRecords, GlucoMenDevice.maxKetoneRecords),
                                          deadline: deadline, first: device.ketoneRecordBlock, blocksPerRecord: GlucoMenDevice.ketoneRecordBlockCount)
            readout.complete = ketoneRun.complete
            readout.recordsRead += ketoneRun.read
            readout.ketones = ketoneWalk.fresh
            readout.unsupportedUnits += ketoneWalk.unsupportedUnits
            readout.skippedFuture += ketoneWalk.skippedFuture
        }
        log("read \(readout.recordsRead) records: \(readout.glucose.count) new glucose, \(readout.ketones.count) new ketone, complete \(readout.complete)")
        return .success(readout)
    }

    /// Reads records `count - 1` down to 0 until the walk says stop. `complete` is false when a read
    /// failed or the time ran out before it did.
    private func records(_ state: inout GlucoMenWalk, source: GlucoMenBlockSource, count: Int, deadline: Date,
                         first: (Int) -> Int, blocksPerRecord: Int) async -> (complete: Bool, read: Int) {
        var index = count - 1
        var read = 0
        while index >= 0 {
            guard now() < deadline else {
                log("time budget used up at record \(index)")
                return (false, read)
            }
            guard let bytes = await self.read(source, block: first(index), count: blocksPerRecord),
                  let record = GlucoMenRecord.parse(bytes) else {
                log("record \(index) could not be read")
                return (false, read)
            }
            read += 1
            if !state.offer(record) { break }
            index -= 1
        }
        return (true, read)
    }

    /// One read, tried up to three times: a tag that drops out of the field for a moment is common.
    private func read(_ source: GlucoMenBlockSource, block: Int, count: Int) async -> [UInt8]? {
        guard block >= 0, block + count <= 0x10000 else { return nil }
        for attempt in 0..<Self.attemptsPerRead {
            if let bytes = try? await source.readBlocks(first: block, count: count),
               bytes.count == count * GlucoMenDevice.bytesPerBlock {
                return bytes
            }
            log("read of block \(block) failed (attempt \(attempt + 1))")
            if attempt + 1 < Self.attemptsPerRead && retryDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000))
            }
        }
        return nil
    }
}

// MARK: - Import

/// A meter this phone has read, for the list on the settings screen.
struct GlucoMenMeter: Codable, Equatable, Identifiable {
    var serial: String
    var lastScan: Date
    var glucoseImported: Int
    var ketonesImported: Int

    var id: String { serial }
}

/// The meters read so far (UserDefaults JSON, excluded from backups) and the one setting.
enum GlucoMenStore {
    static let key = "glucoMenMeters"
    static let ketonesKey = "glucoMenReadKetones"

    static func meters(defaults: UserDefaults = .standard) -> [GlucoMenMeter] {
        guard let data = defaults.data(forKey: key), let meters = try? JSONDecoder().decode([GlucoMenMeter].self, from: data) else { return [] }
        return meters.sorted { $0.lastScan > $1.lastScan }
    }

    private static func save(_ meters: [GlucoMenMeter], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(meters) { defaults.set(data, forKey: key) }
    }

    static func recordScan(serial: String, glucose: Int, ketones: Int, at date: Date = Date(), defaults: UserDefaults = .standard) {
        var all = meters(defaults: defaults)
        if let position = all.firstIndex(where: { $0.serial == serial }) {
            all[position].lastScan = date
            all[position].glucoseImported += glucose
            all[position].ketonesImported += ketones
        } else {
            all.append(GlucoMenMeter(serial: serial, lastScan: date, glucoseImported: glucose, ketonesImported: ketones))
        }
        save(all, defaults: defaults)
    }

    static func remove(serial: String, defaults: UserDefaults = .standard) {
        save(meters(defaults: defaults).filter { $0.serial != serial }, defaults: defaults)
    }

    /// Ketone results are read by default, as xDrip+ does.
    static func readsKetones(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: ketonesKey) as? Bool ?? true
    }

    static func setReadsKetones(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: ketonesKey)
    }
}

/// Writes a scan into the treatments: glucose results as BG checks (the same path as the Bluetooth
/// meters), ketone results as notes.
enum GlucoMenImport {
    static func enteredBy(serial: String) -> String { "GlucoMen " + serial }

    /// The BG checks and notes of the last month, for the walk's "already known" test.
    static func existing(coreDataManager: CoreDataManager, now: Date = Date()) -> GlucoMenExisting {
        let from = now.addingTimeInterval(-GlucoMenWalk.monthSeconds - 3600)
        let treatments = TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getLatestTreatments(limit: nil, fromDate: from)
            .filter { !$0.treatmentdeleted }
        return GlucoMenExisting(
            glucose: treatments.filter { $0.treatmentType == .BgCheck }.map { GlucoMenExisting.Glucose(date: $0.date, mgDl: $0.value) },
            notes: treatments.filter { $0.treatmentType == .Note }.compactMap { treatment in
                treatment.notes.map { GlucoMenExisting.Note(date: treatment.date, text: $0) }
            })
    }

    /// - returns: how many BG checks and notes were added.
    @discardableResult
    static func save(_ readout: GlucoMenReadout, coreDataManager: CoreDataManager,
                     defaults: UserDefaults = .standard) -> (glucose: Int, ketones: Int) {
        let source = enteredBy(serial: readout.serial)
        let records = readout.glucose.enumerated().map { GlucoseMeterRecord(sequence: $0.offset, date: $0.element.date, mgDl: $0.element.mgDl) }
        let glucose = GlucoseMeterImport.save(records, meterName: source, coreDataManager: coreDataManager)

        let context = coreDataManager.mainManagedObjectContext
        for reading in readout.ketones {
            _ = TreatmentEntry(date: reading.date, value: 0, treatmentType: .Note, nightscoutEventType: ConstantsNightscout.noteEventType,
                               enteredBy: source, notes: reading.ketoneNote, nsManagedObjectContext: context)
        }
        if !readout.ketones.isEmpty { coreDataManager.saveChanges() }
        if glucose > 0 || !readout.ketones.isEmpty { defaults.nightscoutSyncRequired = true }
        return (glucose, readout.ketones.count)
    }
}

// MARK: - CoreNFC

/// What a scan ended with.
enum GlucoMenScanResult {
    case read(GlucoMenReadout)
    /// A tag answered but it is not a GlucoMen the app knows.
    case notAGlucoMen
    case failed
    case cancelled
    case unavailable
}

#if canImport(CoreNFC)
/// One NFC reader session for one meter.
final class GlucoMenScanner: NSObject, NFCTagReaderSessionDelegate {
    private enum ReadError: Error {
        case refused
        case wrongLength
    }

    /// Reads blocks from the tag. The documented extended-read call is tried first. If it fails before
    /// anything has been read, the request is sent once as the raw bytes xDrip+ sends (`sendRequest`,
    /// iOS 14), and whichever works is used from then on: how CoreNFC sets the request flags of an
    /// extended command was not something that could be checked.
    private final class TagSource: GlucoMenBlockSource {
        private let tag: NFCISO15693Tag
        private var succeeded = false
        private var rawRequests = false

        init(tag: NFCISO15693Tag) {
            self.tag = tag
        }

        func readBlocks(first block: Int, count: Int) async throws -> [UInt8] {
            let expected = count * GlucoMenDevice.bytesPerBlock
            if !rawRequests {
                do {
                    let blocks = try await tag.extendedReadMultipleBlocks(requestFlags: .highDataRate,
                                                                          blockRange: NSRange(location: block, length: count))
                    let bytes = blocks.flatMap { Array($0) }
                    guard bytes.count == expected else { throw ReadError.wrongLength }
                    succeeded = true
                    return bytes
                } catch {
                    guard !succeeded else { throw error }
                    guard let bytes = try? await rawRead(block: block, count: count, expected: expected) else { throw error }
                    rawRequests = true
                    succeeded = true
                    return bytes
                }
            }
            return try await rawRead(block: block, count: count, expected: expected)
        }

        private func rawRead(block: Int, count: Int, expected: Int) async throws -> [UInt8] {
            let (flags, data) = try await tag.sendRequest(requestFlags: Int(GlucoMenCommand.requestFlags),
                                                          commandCode: Int(GlucoMenCommand.extendedReadMultipleBlocks),
                                                          data: Data(GlucoMenCommand.readParameters(block: block, count: count)))
            guard !flags.contains(.error), let data else { throw ReadError.refused }
            let bytes = Array(data)
            if bytes.count == expected { return bytes }
            // Tolerate a payload that still carries the response flags byte in front.
            if bytes.count == expected + 1 { return Array(bytes.dropFirst()) }
            throw ReadError.wrongLength
        }
    }

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryGlucoMen)
    private var session: NFCTagReaderSession?
    private var continuation: CheckedContinuation<GlucoMenScanResult, Never>?
    private var includeKetones = true
    private var existing = GlucoMenExisting()
    private var finished = false
    /// A read is running; a session that ends meanwhile (cancelled, timed out) lets it finish, because
    /// its reads fail at once and what came before is kept.
    private var reading = false

    static var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    /// Shows the system NFC sheet and reads the first GlucoMen held to the phone.
    @MainActor
    func scan(includeKetones: Bool, existing: GlucoMenExisting) async -> GlucoMenScanResult {
        guard NFCTagReaderSession.readingAvailable,
              let session = NFCTagReaderSession(pollingOption: [.iso15693], delegate: self, queue: .main) else { return .unavailable }
        self.includeKetones = includeKetones
        self.existing = existing
        finished = false
        reading = false
        session.alertMessage = ExperimentalTexts.text("glucoMen.hold", "Hold the top of the iPhone to the GlucoMen meter and keep it there until the read finishes.")
        self.session = session
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            session.begin()
        }
    }

    private func finish(_ result: GlucoMenScanResult) {
        guard !finished else { return }
        finished = true
        continuation?.resume(returning: result)
        continuation = nil
        session = nil
    }

    private func trace(_ message: String) {
        xdrip.trace("GlucoMen: %{public}@", log: log, category: ConstantsLog.categoryGlucoMen, type: .info, message)
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        trace("session ended: \(error.localizedDescription)")
        guard !reading else { return }
        let code = (error as? NFCReaderError)?.code
        finish(code == .readerSessionInvalidationErrorUserCanceled ? .cancelled : .failed)
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let first = tags.first, case .iso15693(let tag) = first else {
            session.invalidate(errorMessage: ExperimentalTexts.text("glucoMen.notAMeter", "This is not a supported GlucoMen meter."))
            finish(.notAGlucoMen)
            return
        }
        trace("tag identifier \(tag.identifier.map { String(format: "%02X", $0) }.joined())")
        guard let device = GlucoMenDevice.identify(uid: Array(tag.identifier)) else {
            session.invalidate(errorMessage: ExperimentalTexts.text("glucoMen.notAMeter", "This is not a supported GlucoMen meter."))
            finish(.notAGlucoMen)
            return
        }
        reading = true
        Task { @MainActor in
            do {
                try await session.connect(to: first)
            } catch {
                self.trace("connect failed: \(error.localizedDescription)")
                self.reading = false
                session.invalidate(errorMessage: ExperimentalTexts.text("glucoMen.readFailed", "The meter could not be read. Hold the phone still against it and try again."))
                self.finish(.failed)
                return
            }
            var reader = GlucoMenReader(device: device)
            reader.includeKetones = self.includeKetones
            reader.existing = self.existing
            reader.log = { [weak self] message in self?.trace(message) }
            let result = await reader.run(source: TagSource(tag: tag))
            self.reading = false
            switch result {
            case .success(let readout):
                session.alertMessage = ExperimentalTexts.text("glucoMen.done", "Meter read.")
                session.invalidate()
                self.finish(.read(readout))
            case .failure:
                session.invalidate(errorMessage: ExperimentalTexts.text("glucoMen.readFailed", "The meter could not be read. Hold the phone still against it and try again."))
                self.finish(.failed)
            }
        }
    }
}
#endif

// MARK: - Settings

/// The scan button, the ketone choice and the meters read so far.
struct GlucoMenSettingsView: View {
    @State private var meters = GlucoMenStore.meters()
    @State private var readsKetones = GlucoMenStore.readsKetones()
    @State private var isScanning = false
    @State private var message: String?
    #if canImport(CoreNFC)
    @State private var scanner = GlucoMenScanner()
    #endif

    var body: some View {
        List {
            Section(footer: Text(ExperimentalTexts.text("glucoMen.scanFooter", "Hold the top of the iPhone against the meter until the read finishes. The newest results are read first and reading stops at the first one that is already logged, so a second scan is quick. Results from the last 30 days become BG checks. The meter's clock is taken as this phone's time."))) {
                Button {
                    Task { await scan() }
                } label: {
                    HStack {
                        Label(ExperimentalTexts.text("glucoMen.scan", "Scan a GlucoMen meter"), systemImage: "wave.3.right")
                        if isScanning { Spacer(); ProgressView() }
                    }
                }
                .disabled(isScanning)
                Toggle(ExperimentalTexts.text("glucoMen.ketones", "Also read ketone results"),
                       isOn: Binding(get: { readsKetones }, set: { readsKetones = $0; GlucoMenStore.setReadsKetones($0) }))
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            if !meters.isEmpty {
                Section(header: Text(ExperimentalTexts.text("glucoMen.known", "Meters")),
                        footer: Text(ExperimentalTexts.text("glucoMen.knownFooter", "Ketone results are added as notes. Removing a meter only clears this list, not the BG checks or notes."))) {
                    ForEach(meters) { meter in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(meter.serial)
                            Text(String(format: ExperimentalTexts.text("glucoMen.imported", "%d readings, %d ketone results"), meter.glucoseImported, meter.ketonesImported)
                                 + " · " + meter.lastScan.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { meters[$0].serial }.forEach { GlucoMenStore.remove(serial: $0) }
                        meters = GlucoMenStore.meters()
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("glucoMen.title", "GlucoMen (NFC)"))
    }

    @MainActor
    private func scan() async {
        message = nil
        #if canImport(CoreNFC)
        guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else {
            message = ExperimentalTexts.text("glucoMen.saveFailed", "The results could not be saved.")
            return
        }
        isScanning = true
        let result = await scanner.scan(includeKetones: readsKetones, existing: GlucoMenImport.existing(coreDataManager: coreDataManager))
        isScanning = false
        switch result {
        case .read(let readout):
            let added = GlucoMenImport.save(readout, coreDataManager: coreDataManager)
            GlucoMenStore.recordScan(serial: readout.serial, glucose: added.glucose, ketones: added.ketones)
            meters = GlucoMenStore.meters()
            message = Self.summary(readout: readout, added: added)
        case .notAGlucoMen:
            message = ExperimentalTexts.text("glucoMen.notAMeter", "This is not a supported GlucoMen meter.")
        case .failed:
            message = ExperimentalTexts.text("glucoMen.readFailed", "The meter could not be read. Hold the phone still against it and try again.")
        case .unavailable:
            message = ExperimentalTexts.text("glucoMen.unavailable", "NFC is not available on this device.")
        case .cancelled:
            break
        }
        #else
        message = ExperimentalTexts.text("glucoMen.unavailable", "NFC is not available on this device.")
        #endif
    }

    /// What the person is told after a scan.
    static func summary(readout: GlucoMenReadout, added: (glucose: Int, ketones: Int)) -> String {
        var lines: [String] = []
        if added.glucose == 0 && added.ketones == 0 {
            lines.append(ExperimentalTexts.text("glucoMen.nothingNew", "Nothing new on this meter."))
        } else {
            if added.glucose > 0 {
                lines.append(String(format: ExperimentalTexts.text("glucoMen.addedGlucose", "%d readings added as BG checks."), added.glucose))
            }
            if added.ketones > 0 {
                lines.append(String(format: ExperimentalTexts.text("glucoMen.addedKetones", "%d ketone results added as notes."), added.ketones))
            }
        }
        if readout.unsupportedUnits > 0 {
            lines.append(ExperimentalTexts.text("glucoMen.mgdl", "Results shown in mg/dL are not supported yet and were skipped."))
        }
        if !readout.complete {
            lines.append(ExperimentalTexts.text("glucoMen.partial", "The read was cut short: older results may be missing. Scan again to get them."))
        }
        return lines.joined(separator: " ")
    }
}
