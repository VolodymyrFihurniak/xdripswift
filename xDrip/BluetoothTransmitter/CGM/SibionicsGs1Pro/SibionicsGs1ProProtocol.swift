//
//  SibionicsGs1ProProtocol.swift
//  xdrip
//
//  Wire protocol of the Sibionics GS1 Pro (sold in China), ported from Glucy (formerly JugglucoNG)
//  `drivers/sibionics/SibionicsV3Protocol.kt` and the label rules of `SibionicsRegistry.kt`, GPL-3.0, see
//  THIRD_PARTY_NOTICES.md. Glucy calls its GS1 Pro driver experimental: it derived the protocol from the vendor library and
//  only parts of it are confirmed on a sensor (see docs/sibionics-gs1-pro.md).
//
//  The framing (`len cmd payload crc`), the ciphers (plain or AES-128 OFB with the sensor's address in the IV), the second
//  cipher layer on the glucose fields and the 16 byte record are the ones of the GS3 China (`SibionicsGs3Protocol.swift`) and
//  are used from there. The commands, the session keys, the activation and the replies are different.
//
//  Pure functions only, no CoreBluetooth.
//

import CommonCrypto
import Foundation

enum SibionicsGs1ProProtocol {

    // MARK: - identifiers (FF30, FF31, FF32, 180A and 2A25 are the ones of the GS3 China)

    static let modelNumberUUID = "2A24"
    static let batteryServiceUUID = "180F"
    static let batteryLevelUUID = "2A19"

    // MARK: - commands

    static let cmdAuth: UInt8 = 0xE2
    static let cmdSysInfo: UInt8 = 0xF0
    static let cmdBindInSingle: UInt8 = 0x38
    static let cmdBindInDual: UInt8 = 0x34
    static let cmdBindIn: UInt8 = 0x35
    static let cmdGetData: UInt8 = 0x39
    /// Commands of the glucose pages the sensor sends; 0x39 answers a history request, 0x32 is pushed live.
    static let pageCommands: Set<UInt8> = [0x30, 0x32, 0x36, 0x39]

    // MARK: - reply types

    static let replyAuth = 0xC0E3
    static let replyHistory = 0xC03A
    static let replyActivation = 0xC045

    /// The reply type of a 5 byte acknowledgement, by the command it acknowledges.
    private static let acknowledgementTypes: [UInt8: Int] = [
        0x00: 0xC001, 0x04: 0xC005, 0x10: 0xC011, 0x11: 0xC012,
        0x30: 0xC031, 0x31: 0xC032, 0x32: 0xC031, 0x33: 0xC032,
        0x36: 0xC031, 0x37: 0xC032, 0x39: 0xC03A, 0x3A: 0xC03B,
        0xE0: 0xC0E1, 0xE2: 0xC0E3
    ]

    static let sysInfoClock: UInt8 = 3
    static let sysInfoSerialNumber: UInt8 = 14
    static let sysInfoExam: UInt8 = 18

    /// The smallest frame, CRC included, of each SysInfo subtype: a shorter one is not read, so a truncated clock reply never
    /// looks like a sensor that was never activated.
    private static let sysInfoMinimumSizes: [UInt8: Int] = [
        1: 8, 2: 5, 3: 20, 4: 9, 5: 20, 6: 37, 7: 13, 8: 8, 9: 5, 10: 5, 12: 7, 13: 17, 14: 29, 15: 5, 16: 5, 17: 5, 18: 40
    ]

    /// A refused history request with this argument asked for a record the sensor does not have yet.
    static let historyErrorStartAhead: UInt8 = 5

    /// Records asked for by one history request.
    static let historyCount = 10

    // MARK: - keys

    struct SessionKey: Equatable {
        let label: String
        let bytes: [UInt8]
    }

    /// The session keys of the Chinese app (com.sisensing.sisensingcgm, the same key as the GS3 China) and of the European one
    /// (com.sisensing.sijoy), tried in this order.
    static let sessionKeys: [SessionKey] = [
        SessionKey(label: "cn", bytes: SibionicsGs3Protocol.sessionKey),
        SessionKey(label: "eu", bytes: Array("THE544U0TYITE461".utf8))
    ]

    // MARK: - identity and codes

    /// The 12 bytes of a user id: a number that fits in 63 bits goes in big endian behind four zero bytes, anything else is
    /// the start of its SHA-256. They are the nonce of the authentication and the identity of the activation.
    static func userIDBytes(_ userID: String) -> [UInt8] {
        if !userID.isEmpty, userID.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int64(userID) {
            var output = [UInt8](repeating: 0, count: 12)
            for index in 0 ..< 8 {
                output[4 + index] = UInt8(truncatingIfNeeded: value >> ((7 - index) * 8))
            }
            return output
        }
        let bytes = Array(userID.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
        return Array(digest.prefix(12))
    }

    /// The four character sensitivity code of a label as ASCII bytes. Nil for anything else: a sensor must never be
    /// activated with a made up code.
    static func sensitivityCodeBytes(_ code: String) -> [UInt8]? {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
        let bytes = Array(cleaned.utf8)
        guard bytes.count == 4, bytes.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) }) else { return nil }
        return bytes
    }

    // MARK: - request builders (plaintext, the session applies the frame cipher)

    static func buildAuth(mac: [UInt8], userIDBytes: [UInt8], sessionKey: [UInt8]) -> [UInt8] {
        SibionicsGs3Protocol.frame(cmdAuth, [0x00] + mac + sessionKey + userIDBytes)
    }

    static func buildSysInfo(_ subtype: UInt8) -> [UInt8] {
        SibionicsGs3Protocol.frame(cmdSysInfo, [subtype])
    }

    /// Activates a factory new sensor with the sensitivity code of its label. It cannot be undone.
    static func buildBindIn(unixSeconds: Int64, userIDBytes: [UInt8], sensitivityCode: [UInt8]) -> [UInt8] {
        SibionicsGs3Protocol.frame(cmdBindInSingle, littleEndian(unixSeconds, count: 4) + userIDBytes + sensitivityCode)
    }

    static func buildHistoryRequest(first: Int) -> [UInt8] {
        SibionicsGs3Protocol.frame(cmdGetData, littleEndian(Int64(first), count: 2) + littleEndian(Int64(historyCount), count: 2))
    }

    // MARK: - incoming frames

    struct Page: Equatable {
        let command: UInt8
        let startIndex: Int
        /// The trailing 16 bit field: how many records the sensor holds beyond this page.
        let trailer: Int
        /// `ageRecords` counts the records the sensor holds after each one.
        let records: [SibionicsGs3Protocol.Record]

        var isHistoryPage: Bool { command == SibionicsGs1ProProtocol.cmdGetData }
        /// The newest record the sensor holds, as this page tells it; -1 for an empty page.
        var sensorLastIndex: Int { records.map { $0.index + $0.ageRecords }.max() ?? -1 }
    }

    enum Message: Equatable, CustomStringConvertible {
        /// `04 <cmd> <result> <argument> CRC`.
        case acknowledgement(replyType: Int, result: UInt8, argument: UInt8)
        /// The 10 byte reply to an activation.
        case activation(replyType: Int, result: UInt8, argument: UInt8, activationSeconds: Int64)
        case sysInfo(subtype: UInt8, payload: [UInt8])
        case page(Page)
        case unparsed([UInt8])

        var description: String {
            switch self {
            case let .acknowledgement(replyType, result, argument):
                return "Ack(type=\(String(format: "0x%04X", replyType)), result=\(result), arg=\(argument))"
            case let .activation(replyType, result, argument, activationSeconds):
                return "Activation(type=\(String(format: "0x%04X", replyType)), result=\(result), arg=\(argument), time=\(activationSeconds))"
            case let .sysInfo(subtype, payload):
                return "SysInfo(subtype=\(subtype), payload=\(SibionicsGs3Protocol.hex(payload)))"
            case let .page(page):
                return "Page(cmd=\(String(format: "0x%02X", page.command)), start=\(page.startIndex), count=\(page.records.count), trailer=\(page.trailer))"
            case let .unparsed(plain):
                return "Unparsed(\(SibionicsGs3Protocol.hex(plain)))"
            }
        }
    }

    static func parse(_ plain: [UInt8]) -> Message {
        guard SibionicsGs3Protocol.isValidFrame(plain) else { return .unparsed(plain) }
        let command = plain[1]
        if command == cmdSysInfo {
            guard plain.count >= 4, let minimum = sysInfoMinimumSizes[plain[2]], plain.count >= minimum else {
                return .unparsed(plain)
            }
            return .sysInfo(subtype: plain[2], payload: Array(plain[3 ..< plain.count - 1]))
        }
        if command == cmdBindInDual || command == cmdBindIn || command == cmdBindInSingle {
            guard plain.count == 10 else { return .unparsed(plain) }
            let replyType = command == cmdBindInDual ? 0xC038 : (command == cmdBindInSingle ? replyActivation : 0xC039)
            let result = plain[2]
            let time = Int32(bitPattern: UInt32(truncatingIfNeeded: SibionicsGs3Protocol.u32(plain, at: 4)))
            return .activation(replyType: replyType, result: result, argument: result == 0 ? plain[3] : 0, activationSeconds: Int64(time))
        }
        if pageCommands.contains(command) && plain.count > 5 {
            return parsePage(plain, command: command).map(Message.page) ?? .unparsed(plain)
        }
        if let replyType = acknowledgementTypes[command], plain.count == 5 {
            return .acknowledgement(replyType: replyType, result: plain[2], argument: plain[3])
        }
        return .unparsed(plain)
    }

    private static func parsePage(_ plain: [UInt8], command: UInt8) -> Page? {
        let count = Int(plain[2])
        let recordSize = SibionicsGs3Protocol.recordSize
        guard plain.count == 5 + count * recordSize + 3 else { return nil }
        guard count > 0 else { return Page(command: command, startIndex: 0, trailer: 0, records: []) }
        let start = SibionicsGs3Protocol.u16(plain, at: 3)
        let trailer = SibionicsGs3Protocol.u16(plain, at: plain.count - 3)
        let records = (0 ..< count).map { position -> SibionicsGs3Protocol.Record in
            let base = 5 + position * recordSize
            let raw = Array(plain[base ..< base + recordSize])
            return SibionicsGs3Protocol.Record(
                index: start + position,
                glucoseX10: SibionicsGs3Protocol.decryptGlucoseField(SibionicsGs3Protocol.u16(raw, at: 4)),
                trend: SibionicsGs3Trend(code: Int(raw[10] & 0x07)),
                ageRecords: trailer + count - 1 - position,
                raw: raw
            )
        }
        return Page(command: command, startIndex: start, trailer: trailer, records: records)
    }

    /// The SysInfo 3 clock reply; the payload starts after the subtype. Times are signed 32 bit seconds.
    static func parseClock(_ payload: [UInt8]) -> SibionicsGs3Protocol.ClockInfo? {
        guard payload.count >= 16 else { return nil }
        func seconds(_ offset: Int) -> Int64 {
            Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: SibionicsGs3Protocol.u32(payload, at: offset))))
        }
        return SibionicsGs3Protocol.ClockInfo(
            startover: SibionicsGs3Protocol.u16(payload, at: 0),
            activationTimeSeconds: seconds(2),
            currentTimeSeconds: seconds(6),
            lastTimeSeconds: seconds(10),
            lastIndex: SibionicsGs3Protocol.u16(payload, at: 14)
        )
    }

    // MARK: - helpers

    private static func littleEndian(_ value: Int64, count: Int) -> [UInt8] {
        (0 ..< count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
}

// MARK: - package label

/// The GS1 Data Matrix on a GS1 Pro package: GTIN (01), dates (11, 17), batch (10), serial (21) and the additional
/// identifier (240), whose last eight characters are the printed connection code. The code's last four characters are the
/// factory sensitivity that the activation sends.
struct SibionicsGs1ProLabel: Codable, Equatable {
    let batch: String
    let serial: String
    let additional: String

    var connectionCode: String { String(additional.suffix(8)) }

    var sensitivityCode: String { String(connectionCode.suffix(4)) }

    /// The name the sensor advertises: characters 3 to 8 of the batch and the first four of the connection code.
    var bluetoothIdentity: String { String(batch.dropFirst(2).prefix(6)) + String(connectionCode.prefix(4)) }

    /// Whether `name` is this sensor's: the identity, possibly inside a longer advertised name.
    func matches(advertisedName name: String?) -> Bool {
        guard let name, bluetoothIdentity.count >= 6 else { return false }
        return Self.normalized(name).contains(bluetoothIdentity)
    }

    /// Upper case, letters and digits only.
    static func normalized(_ value: String) -> String {
        String(value.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
    }

    private static let generalPattern = try! NSRegularExpression(
        pattern: "^\u{1D}?01(\\d{14})11\\d{6}17\\d{6}10[A-Z0-9]{8,20}\u{1D}?21([A-Z0-9]{10,20})(?:\u{1D}?240([A-Z0-9]{8,20}))?\u{1D}?$"
    )

    private static let fieldPattern = try! NSRegularExpression(
        pattern: "^\u{1D}?01\\d{14}\u{1D}?11\\d{6}\u{1D}?17\\d{6}\u{1D}?10([A-Z0-9]+?)\u{1D}?21([A-Z0-9]+?)\u{1D}?240([A-Z0-9]+)\u{1D}?$"
    )

    /// Reads a scanned payload. `.otherSensorType` is a Sibionics label of another sensor (no connection code, or the serial
    /// form of a Sibionics 2).
    static func parse(_ payload: String) -> Result<SibionicsGs1ProLabel, SibionicsSensorLabel.ParseError> {
        let cleaned = SibionicsSensorLabel.cleanPayload(payload)
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        guard let general = generalPattern.firstMatch(in: cleaned, range: range),
              let gtinRange = Range(general.range(at: 1), in: cleaned),
              let serialRange = Range(general.range(at: 2), in: cleaned),
              SibionicsSensorLabel.isSibionicsGTIN(String(cleaned[gtinRange])) else {
            return .failure(.notSibionicsLabel)
        }
        let serial = String(cleaned[serialRange])
        guard !serial.hasPrefix("P"), !serial.hasPrefix("XPT") else { return .failure(.otherSensorType) }
        guard let fields = fieldPattern.firstMatch(in: cleaned, range: range),
              let batchRange = Range(fields.range(at: 1), in: cleaned),
              let serial21Range = Range(fields.range(at: 2), in: cleaned),
              let additionalRange = Range(fields.range(at: 3), in: cleaned) else {
            return .failure(.otherSensorType)
        }
        let label = SibionicsGs1ProLabel(
            batch: String(cleaned[batchRange]),
            serial: String(cleaned[serial21Range]),
            additional: String(cleaned[additionalRange])
        )
        guard label.batch.count >= 8, label.serial.count >= 8, label.additional.count >= 8 else {
            return .failure(.otherSensorType)
        }
        return .success(label)
    }
}
