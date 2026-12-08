//
//  CareSensAirProtocol.swift
//  xdrip
//
//  Wire formats of the CareSens Air (i-SENS) CGM, ported from JugglucoNG `drivers/caresens`
//  (`CareSensAirProtocol`, `CareSensAirInfoAssembler`; GPL-3.0, see THIRD_PARTY_NOTICES.md). Pure functions
//  only: no Bluetooth, no storage, so every line can be checked against JugglucoNG's own test vectors.
//  The connection is `CGMCareSensAirTransmitter`, the session and journal `CareSensAirSession.swift`, the
//  calibration engine (JugglucoNG's open Kotlin engine) `CareSensAirKotlinEngine.swift`.
//
//  Not ported on purpose: the GS1 QR payload (`CareSensAirQr`). On Android the QR gives the serial and the
//  pairing PIN before the first connection; on iOS the serial is read from the transmitter and the PIN is typed
//  into the system's pairing dialog, so nothing has to be scanned.
//
//  Never compiled here and never tried on a real sensor.
//

import CommonCrypto
import Foundation

// MARK: - constants

enum CareSensAirGATT {
    static let service = "C4DE9A20-5A9D-11E9-8647-D663BD873D93"
    static let serial = "C4DE8544-5A9D-11E9-8647-D663BD873D93"
    static let software = "C4DE89AE-5A9D-11E9-8647-D663BD873D93"
    static let data = "C4DE9B74-5A9D-11E9-8647-D663BD873D93"
    static let control = "C4DE9EE4-5A9D-11E9-8647-D663BD873D93"
    static let registration = "C4DEC61C-5A9D-11E9-8647-D663BD873D93"
    /// The transmitter advertises as "CSAir " plus the last four characters of its serial.
    static let advertisedNamePrefix = "CSAir "
}

enum CareSensAirFactoryConfig {
    /// `DeviceInfo3Obj`: the factory block the calibration engine opens from.
    static let packedBytes = 446
    static let startOffset = 442
    static let recordIntervalSeconds: Int64 = 300
    /// 16 days of five-minute readings.
    static let maxSequence = 4608
}

/// Transmitter times below this are not real clock readings (JugglucoNG `CARESENS_LEGACY_CLOCK_SENTINEL`).
let careSensAirLegacyClockSentinel: Int64 = 31_532_400

// MARK: - checksums

enum CareSensAirChecksum {

    /// CRC-16/CCITT-FALSE (initial value 0xFFFF, polynomial 0x1021), over the first `length` bytes.
    static func crc16(_ bytes: [UInt8], length: Int? = nil) -> Int {
        var crc = 0xFFFF
        for index in 0..<min(length ?? bytes.count, bytes.count) {
            let swapped = ((crc << 8) | (crc >> 8)) & 0xFFFF
            let mixed = swapped ^ Int(bytes[index])
            let folded = mixed ^ ((mixed & 0xFF) >> 4)
            crc = (folded ^ (folded << 12) ^ ((folded & 0xFF) << 5)) & 0xFFFF
        }
        return crc
    }

    /// CRC-32 as zlib computes it (the journal's per-entry checksum).
    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}

// MARK: - little-endian reading

enum CareSensAirBytes {
    static func u8(_ bytes: [UInt8], _ index: Int) -> Int { return Int(bytes[index]) }

    static func u16(_ bytes: [UInt8], _ index: Int) -> Int {
        return Int(bytes[index]) | (Int(bytes[index + 1]) << 8)
    }

    static func u32(_ bytes: [UInt8], _ index: Int) -> Int64 {
        var value: Int64 = 0
        for k in 0..<4 {
            value |= Int64(bytes[index + k]) << (8 * Int64(k))
        }
        return value
    }

    static func float32(_ bytes: [UInt8], _ index: Int) -> Float {
        return Float(bitPattern: UInt32(truncatingIfNeeded: u32(bytes, index)))
    }

    /// ASCII text of a fixed field with the trailing NUL padding removed.
    static func asciiField(_ bytes: [UInt8], _ index: Int, _ size: Int) -> String {
        var field = Array(bytes[index..<index + size])
        while field.last == 0 { field.removeLast() }
        return String(decoding: field, as: UTF8.self)
    }

    static func isVisibleAscii(_ byte: UInt8) -> Bool { return byte >= 0x21 && byte <= 0x7E }

    static func hasHeader(_ frame: [UInt8], opcode: Int, subOpcode: Int, minimumSize: Int = 2) -> Bool {
        return frame.count >= max(2, minimumSize) && Int(frame[0]) == opcode && Int(frame[1]) == subOpcode
    }
}

// MARK: - firmware version

/// Numeric revisions when both sides have one, the legacy text comparison for anything else.
struct CareSensAirVersion: Comparable {
    let text: String
    private let components: [Int]?

    static let v1_3 = CareSensAirVersion.parse("1.3")
    static let v1_4 = CareSensAirVersion.parse("1.4")
    static let v1_5 = CareSensAirVersion.parse("1.5")

    static func parse(_ value: String) -> CareSensAirVersion {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        let numeric = value.allSatisfy { ($0 >= "0" && $0 <= "9") || $0 == "." } && !parts.contains(where: { $0 == nil })
        return CareSensAirVersion(text: value, components: numeric ? parts.compactMap { $0 } : nil)
    }

    /// Negative, zero or positive like Kotlin's `compareTo`.
    func compare(to other: CareSensAirVersion) -> Int {
        guard let a = components, let b = other.components else {
            return Self.compareText(text, other.text)
        }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }
        return 0
    }

    private static func compareText(_ left: String, _ right: String) -> Int {
        let a = Array(left.utf16)
        let b = Array(right.utf16)
        for index in 0..<min(a.count, b.count) where a[index] != b[index] {
            return a[index] < b[index] ? -1 : 1
        }
        return a.count == b.count ? 0 : (a.count < b.count ? -1 : 1)
    }

    static func < (lhs: CareSensAirVersion, rhs: CareSensAirVersion) -> Bool { return lhs.compare(to: rhs) < 0 }
    static func == (lhs: CareSensAirVersion, rhs: CareSensAirVersion) -> Bool { return lhs.compare(to: rhs) == 0 }
}

// MARK: - frames

enum CareSensAirProtocol {

    private static let app = 0xC0
    private static let factoryInfo = 0xC2
    private static let time = 0xC3
    private static let count = 0xC4
    private static let recordOpcode = 0xC5
    private static let appId = "csair"
    private static let appIdFrameBytes = 35
    static let recordBytes = 84
    private static let adcSampleCount = 30
    private static let authProtocolKey = "tq1Tg265o4UFD8tfPvNqUCiYyCxkhdZV"

    // MARK: requests

    /// Firmware before 1.4 takes a fixed payload; later firmware wants the serial encrypted with AES-256-CBC (the
    /// IV is built from the serial, the first 16 ciphertext bytes are sent). Nil for a serial that is not 6 or more
    /// visible ASCII characters.
    static func authentication(software: CareSensAirVersion, transmitterSerial: String) -> [UInt8]? {
        if software < CareSensAirVersion.v1_4 {
            return [UInt8(app), 1, 0x10, 0x27, 0, 0, 0, 0, 1, 0, 0]
        }
        let serial = Array(transmitterSerial.utf8)
        guard serial.count >= 6, serial.allSatisfy(CareSensAirBytes.isVisibleAscii) else { return nil }
        let suffix = Array(serial.suffix(6))
        let iv = suffix + suffix + Array(serial.suffix(4))
        guard let encrypted = aes256CBC(input: serial, key: Array(authProtocolKey.utf8), iv: iv), encrypted.count >= 16 else { return nil }
        return [UInt8(app), 1] + Array(encrypted.prefix(16))
    }

    static func registerApp(unusedSensor: Bool) -> [UInt8] {
        var frame = [UInt8](repeating: 0, count: appIdFrameBytes)
        frame[0] = UInt8(app)
        frame[1] = 3
        for (offset, byte) in appId.utf8.enumerated() {
            frame[2 + offset] = byte
        }
        frame[frame.count - 1] = unusedSensor ? 1 : 0
        return frame
    }

    static func requestStartInfo() -> [UInt8] { return commandWithU32(app, 2, 0)! }

    static func requestFactoryInfo() -> [UInt8] { return [UInt8(factoryInfo), 1] }

    static func syncTime(unixSeconds: Int64) -> [UInt8]? { return commandWithU32(time, 2, unixSeconds) }

    static func requestRecords(lastProcessedSequence: Int64) -> [UInt8]? { return commandWithU32(count, 1, lastProcessedSequence) }

    static func requestRecordCount() -> [UInt8] { return [UInt8(recordOpcode), 1] }

    private static func commandWithU32(_ opcode: Int, _ subOpcode: Int, _ value: Int64) -> [UInt8]? {
        guard value >= 0, value <= 0xFFFF_FFFF else { return nil }
        return [UInt8(opcode), UInt8(subOpcode)] + (0..<4).map { UInt8((value >> (8 * Int64($0))) & 0xFF) }
    }

    // MARK: replies

    struct RegistrationReply: Equatable {
        let statusCode: Int
        let matchesAppId: Bool
        var accepted: Bool { return statusCode == 0 && matchesAppId }
    }

    static func parseRegistration(_ frame: [UInt8]) -> RegistrationReply? {
        guard CareSensAirBytes.hasHeader(frame, opcode: app, subOpcode: 3, minimumSize: appIdFrameBytes) else { return nil }
        var text = Array(frame[2..<frame.count - 1])
        while let first = text.first, first <= 0x20 { text.removeFirst() }
        while let last = text.last, last <= 0x20 { text.removeLast() }
        return RegistrationReply(statusCode: Int(frame[frame.count - 1]), matchesAppId: String(decoding: text, as: UTF8.self) == appId)
    }

    struct ApplicationInfo: Equatable {
        var deviceTimeSeconds: Int64
        var userId: Int64
        var dataCountPerSet: Int
        var adcInterval: Int
        var qcResult: Int?
        var keyCheckResult: Int?
    }

    static func parseApplicationInfo(_ frame: [UInt8], software: CareSensAirVersion) -> ApplicationInfo? {
        guard CareSensAirBytes.hasHeader(frame, opcode: app, subOpcode: 1, minimumSize: 13) else { return nil }
        let hasChecks = software >= CareSensAirVersion.v1_5 && frame.count >= 32
        return ApplicationInfo(
            deviceTimeSeconds: CareSensAirBytes.u32(frame, 2),
            userId: CareSensAirBytes.u32(frame, 6),
            dataCountPerSet: CareSensAirBytes.u8(frame, 10),
            adcInterval: CareSensAirBytes.u16(frame, 11),
            qcResult: hasChecks ? CareSensAirBytes.u8(frame, 30) : nil,
            keyCheckResult: hasChecks ? CareSensAirBytes.u8(frame, 31) : nil)
    }

    struct StartInfo: Equatable {
        let eapp: Float
        let vref: Float
        let elapsedSeconds: Int64
    }

    /// Firmware 1.3 and later send `eapp` and `vref` as IEEE floats, earlier firmware as fixed point (ten millionths).
    static func parseStartInfo(_ frame: [UInt8], software: CareSensAirVersion) -> StartInfo? {
        guard CareSensAirBytes.hasHeader(frame, opcode: app, subOpcode: 2, minimumSize: 14) else { return nil }
        let modern = software >= CareSensAirVersion.v1_3
        let eapp = modern ? CareSensAirBytes.float32(frame, 2) : Float(CareSensAirBytes.u32(frame, 2)) / 1.0e7
        let vref = modern ? CareSensAirBytes.float32(frame, 6) : Float(CareSensAirBytes.u32(frame, 6)) / 1.0e7
        return StartInfo(eapp: eapp, vref: vref, elapsedSeconds: CareSensAirBytes.u32(frame, 10))
    }

    static func parseRecordCount(_ frame: [UInt8]) -> Int? {
        return CareSensAirBytes.hasHeader(frame, opcode: count, subOpcode: 1, minimumSize: 4) ? CareSensAirBytes.u16(frame, 2) : nil
    }

    struct RawRecord {
        let deviceError: Int
        let rCount: Int
        let aCount: Int64
        let misc: Int64
        let sequence: Int64
        let sensorTimestampSeconds: Int64
        let batteryRaw: Int
        let temperatureCelsius: Double
        let samples: [Int]
    }

    static func parseRecord(_ frame: [UInt8]) -> RawRecord? {
        guard CareSensAirBytes.hasHeader(frame, opcode: recordOpcode, subOpcode: 1, minimumSize: recordBytes) else { return nil }
        return RawRecord(
            deviceError: Int(Int8(bitPattern: frame[2])),
            rCount: CareSensAirBytes.u8(frame, 3),
            aCount: CareSensAirBytes.u32(frame, 4),
            misc: CareSensAirBytes.u32(frame, 8),
            sequence: CareSensAirBytes.u32(frame, 12),
            sensorTimestampSeconds: CareSensAirBytes.u32(frame, 16),
            batteryRaw: CareSensAirBytes.u16(frame, 20),
            temperatureCelsius: Double(CareSensAirBytes.u16(frame, 22)) / 100.0,
            samples: (0..<adcSampleCount).map { CareSensAirBytes.u16(frame, 24 + $0 * 2) })
    }

    // MARK: AES

    private static func aes256CBC(input: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard !input.isEmpty, key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else { return nil }
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let capacity = output.count
        let status: CCCryptorStatus = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                input.withUnsafeBytes { inputBytes in
                    output.withUnsafeMutableBytes { outputBytes in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                inputBytes.baseAddress, input.count, outputBytes.baseAddress, capacity, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Array(output.prefix(moved))
    }
}

// MARK: - record clock

enum CareSensAirRecordClock {

    /// JugglucoNG's C4/C5 batch arithmetic: a transmitter clock that is a real time is kept; otherwise the record is
    /// dated from the moment it arrived, minus five minutes for every record still to come in its batch (the
    /// unsigned 32 bit wrap of the legacy code is kept).
    static func timestamp(sensorSeconds: Int64, now: Int64, batchCount: Int, batchIndex: Int) -> Int64 {
        if sensorSeconds >= careSensAirLegacyClockSentinel { return sensorSeconds }
        let behind: Int64 = batchCount > 1 ? Int64(batchCount - batchIndex) * 300 : 0
        return (now - behind) & 0xFFFF_FFFF
    }
}

// MARK: - factory info transfer

/// The packed SensorInfo header of the factory transfer, in on-wire units (JugglucoNG `CareSensAirFactoryHeader`).
struct CareSensAirFactoryHeader {
    let sensorVersion: Int
    let ycept: Float
    let slope100: Float
    let slope: Float
    let r2: Float
    let t90: Float
    let slopeRatio: Float
    let lot: String
    let sensorId: String
    let expiry: String
    let stabilizationInterval: Int
    let cgmDataInterval: Int
    let bleAdvInterval: Int
    let bleAdvDuration: Int
    let age: Int
    let allowedList: Int
    let maxGlucose: Float
    let minGlucose: Float
    let libraryVersion: Int

    static func decode(_ payload: [UInt8]) -> CareSensAirFactoryHeader? {
        guard payload.count >= 72 else { return nil }
        return CareSensAirFactoryHeader(
            sensorVersion: CareSensAirBytes.u8(payload, 0),
            ycept: CareSensAirBytes.float32(payload, 1),
            slope100: CareSensAirBytes.float32(payload, 5),
            slope: CareSensAirBytes.float32(payload, 9),
            r2: CareSensAirBytes.float32(payload, 13),
            t90: CareSensAirBytes.float32(payload, 17),
            slopeRatio: CareSensAirBytes.float32(payload, 21),
            lot: CareSensAirBytes.asciiField(payload, 25, 10),
            sensorId: CareSensAirBytes.asciiField(payload, 35, 12),
            expiry: CareSensAirBytes.asciiField(payload, 47, 6),
            stabilizationInterval: CareSensAirBytes.u16(payload, 53),
            cgmDataInterval: CareSensAirBytes.u16(payload, 55),
            bleAdvInterval: CareSensAirBytes.u16(payload, 57),
            bleAdvDuration: CareSensAirBytes.u8(payload, 59),
            age: CareSensAirBytes.u8(payload, 60),
            allowedList: CareSensAirBytes.u16(payload, 61),
            maxGlucose: CareSensAirBytes.float32(payload, 63),
            minGlucose: CareSensAirBytes.float32(payload, 67),
            libraryVersion: CareSensAirBytes.u8(payload, 71))
    }
}

/// Collects one C2 transfer (a header frame, continuation frames and a terminator). Use a fresh instance for each
/// request and connection. The checksum covers the wire bytes; which bytes of the continuation frames mean what is
/// decided by the factory block builder, not here.
final class CareSensAirInfoAssembler {

    enum Failure: Equatable {
        case closed, outOfOrder, frameSize, unexpectedFrame, incomplete, checksum, invalidHeader
    }

    struct Verified {
        let header: CareSensAirFactoryHeader
        let payloadWithChecksum: [UInt8]
        let headerPayloadSize: Int
        let continuationDataSizes: [Int]
        let wireSizes: [Int]
        /// The header payload size followed by the continuation frame sizes as they came over the air.
        var wireChunkSizes: [Int] { return [headerPayloadSize] + wireSizes }
    }

    enum Result {
        case pending
        case rejected(Failure)
        case verified(Verified)
    }

    private static let headerBytes = 72
    private static let transferBytes = 726
    private static let crcBytes = 2

    private var payload = [UInt8](repeating: 0, count: CareSensAirInfoAssembler.transferBytes)
    private var continuationSizes = [Int]()
    private var written = 0
    private var headerPayloadSize = 0
    private var closed = false

    func accept(_ frame: [UInt8]) -> Result {
        if closed { return .rejected(.closed) }
        if CareSensAirBytes.hasHeader(frame, opcode: 0xC2, subOpcode: 1) {
            if written != 0 { return reject(.outOfOrder) }
            if frame.count < Self.headerBytes + 2 || frame.count > Self.transferBytes + 2 { return reject(.frameSize) }
            headerPayloadSize = frame.count - 2
            return append(frame)
        }
        if CareSensAirBytes.hasHeader(frame, opcode: 0xC2, subOpcode: 2) {
            if written == 0 { return reject(.outOfOrder) }
            if frame.count == 2 || frame.count - 2 > payload.count - written { return reject(.frameSize) }
            continuationSizes.append(frame.count - 2)
            return append(frame)
        }
        if CareSensAirBytes.hasHeader(frame, opcode: 0xC2, subOpcode: 3) {
            return finish(frame)
        }
        return reject(.unexpectedFrame)
    }

    private func append(_ frame: [UInt8]) -> Result {
        for (offset, byte) in frame.dropFirst(2).enumerated() {
            payload[written + offset] = byte
        }
        written += frame.count - 2
        return .pending
    }

    private static func crcWord(_ bytes: [UInt8], _ offset: Int) -> Int {
        return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    private func finish(_ terminator: [UInt8]) -> Result {
        if continuationSizes.isEmpty { return reject(.incomplete) }

        // The legacy buffer held up to 724 bytes plus the big-endian CRC. A shorter transfer can still provide the
        // CRC after its data or in a two-byte terminator.
        let inlineOffset = written - Self.crcBytes
        let inlineMatches = inlineOffset >= headerPayloadSize
            && CareSensAirChecksum.crc16(payload, length: inlineOffset) == Self.crcWord(payload, inlineOffset)
        let terminalMatches = terminator.count == 4 && written <= Self.transferBytes - Self.crcBytes
            && CareSensAirChecksum.crc16(payload, length: written) == Self.crcWord(terminator, 2)
        let dataSize: Int
        if inlineMatches && !terminalMatches {
            dataSize = inlineOffset
        } else if terminalMatches && !inlineMatches {
            dataSize = written
        } else {
            return reject(.checksum)
        }

        guard let header = CareSensAirFactoryHeader.decode(payload) else { return reject(.invalidHeader) }
        closed = true
        var sizes = continuationSizes
        var remaining = dataSize - headerPayloadSize
        for index in sizes.indices {
            sizes[index] = min(sizes[index], remaining)
            remaining -= sizes[index]
        }
        let wire = inlineMatches ? Array(payload.prefix(written)) : Array(payload.prefix(written)) + Array(terminator[2..<4])
        return .verified(Verified(header: header, payloadWithChecksum: wire, headerPayloadSize: headerPayloadSize,
                                  continuationDataSizes: sizes, wireSizes: continuationSizes))
    }

    private func reject(_ failure: Failure) -> Result {
        closed = true
        return .rejected(failure)
    }
}
