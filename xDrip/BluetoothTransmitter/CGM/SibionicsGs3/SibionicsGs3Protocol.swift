//
//  SibionicsGs3Protocol.swift
//  xdrip
//
//  Wire protocol of the Sibionics GS3 sensor sold in China, ported from Glucy (formerly JugglucoNG)
//  `drivers/sibionics/SibionicsGs3Protocol.kt` and `SibionicsGs3Identity.kt`, GPL-3.0, see THIRD_PARTY_NOTICES.md.
//  Glucy derived it from static analysis of the vendor app and library; parts of it are confirmed on sensors, the rest is
//  not (see docs/sibionics-gs3-china.md).
//
//  This is not the V120 protocol of Sibionics 1 and 2 (`Sibionics2Protocol.swift`): the sensor reports finished glucose
//  values (mmol/L x 10), so there is no algorithm in the app.
//
//  Plaintext frame:
//      byte 0      len   bytes before the CRC
//      byte 1      cmd
//      byte 2...   payload
//      byte len    crc8  (-sum(bytes[0 ..< len])) & 0xFF
//
//  The whole frame, length byte and CRC included, is encrypted as one buffer, so there is no visible length prefix on air.
//  Every cipher here is a stream cipher (AES-128 in OFB mode, or RC4): the keystream depends only on the byte position,
//  which is what lets a prefix of a ciphertext be decrypted on its own.
//
//  Pure functions only, no CoreBluetooth.
//

import CommonCrypto
import Foundation

/// The trend code of a V3 record (`b10 & 7`). xDrip computes its own trend from the readings; this is shown on the device screen.
enum SibionicsGs3Trend: String, Codable, Equatable {
    case fallingRapidly
    case falling
    case stable
    case rising
    case risingRapidly
    case notDetermined

    init(code: Int) {
        switch code & 0x07 {
        case 0: self = .fallingRapidly
        case 1: self = .falling
        case 2: self = .stable
        case 3: self = .rising
        case 4: self = .risingRapidly
        default: self = .notDetermined
        }
    }
}

enum SibionicsGs3Protocol {

    // MARK: - identifiers

    static let serviceUUID = "FF30"
    static let notifyUUID = "FF31"
    static let writeUUID = "FF32"
    static let deviceInformationServiceUUID = "180A"
    static let serialNumberUUID = "2A25"
    /// Company id of the manufacturer data that carries the identity (little endian on air: `AA 55`).
    static let manufacturerID: UInt16 = 0x55AA
    /// Service data UUID that carries the identity when there is no manufacturer data.
    static let serviceDataUUID = "5347"

    // MARK: - commands

    // requests built by the client
    static let cmdAuthV2: UInt8 = 0x01
    static let cmdTime: UInt8 = 0x03
    static let cmdActivate: UInt8 = 0x0F
    static let cmdIdBind: UInt8 = 0x13
    static let cmdGetDataV2: UInt8 = 0x14
    static let cmdBindIn: UInt8 = 0x35
    static let cmdGetDataV3: UInt8 = 0x39
    static let cmdAuthV3: UInt8 = 0xE2
    static let cmdSysInfo: UInt8 = 0xF0
    /// Sent by the sensor only; its ACK (0xC039) is handled like the BindIn ACK.
    static let cmdBindInAlt: UInt8 = 0x38

    // glucose pages sent by the sensor
    static let cmdDataLive: UInt8 = 0x32
    static let cmdDataHistory: UInt8 = 0x39

    static let sysInfoV3Clock: UInt8 = 0x03
    static let sysInfoV3Ready: UInt8 = 0x0F
    static let sysInfoV2First: UInt8 = 0x01
    static let sysInfoV2Second: UInt8 = 0x07

    static let v3AckResultOK: UInt8 = 1
    static let idBindResultOK: UInt8 = 0
    static let idBindResultWrongAccount: UInt8 = 2

    static let recordSize = 16
    private static let pageHeaderSize = 5
    /// Frame offset 9...10 of the first record.
    private static let recordGlucoseOffset = 4

    /// Records are counted in minutes: the sensor reports one reading per minute.
    static let recordInterval: TimeInterval = 60
    static let recordIntervalMilliseconds: Int64 = 60_000

    static let mgdlPerMmol = 18.0
    static let maximumPlausibleMmol = 50.0

    // MARK: - keys

    /// AES-128 key of the whole frame encryption; also the RC4 key (the same one Sibionics 2 uses).
    static let authKey: [UInt8] = [
        0x01, 0x38, 0x0B, 0x9A, 0x00, 0x5B, 0x02, 0x5D,
        0xCD, 0x9E, 0xC3, 0x99, 0x09, 0x37, 0xAA, 0xE8
    ]

    /// Second layer on the two glucose bytes of every record, used with a zero IV.
    static let glucoseKey: [UInt8] = [
        0x11, 0xB8, 0xAB, 0x00, 0x01, 0x4B, 0x2A, 0x5F,
        0xCB, 0x91, 0xF3, 0xAA, 0x99, 0x27, 0xBF, 0xE0
    ]

    /// The 16 byte session key of the Chinese app (com.sisensing.sisensingcgm).
    static let sessionKey: [UInt8] = Array("GKSHGDU0TYA456G4".utf8)

    /// Fixed, not random: the app sends the same nonce on every auth and bind.
    static let fixedNonce: [UInt8] = [0x1C, 0x7C, 0x8B, 0xDB, 0x4E, 0x02, 0, 0, 0, 0, 0, 0]

    private static let zeroIV = [UInt8](repeating: 0, count: kCCBlockSizeAES128)

    // MARK: - ciphers

    enum FrameCipher: String, Equatable {
        case plain = "PLAIN"
        /// The default: AES-128 OFB, IV = identity MAC (6 bytes) and 10 zero bytes.
        case registeredV3 = "REGISTERED_V3"
        /// Fallback: AES-128 OFB with an all zero IV.
        case aesOfbZero = "AES_OFB_ZERO"
        /// V2 fallback: RC4 with `authKey`.
        case rc4 = "RC4"
    }

    /// Maps a wire request or ACK command byte to the vendor parser's `u16 reply_ack_type`. On the wire an ACK repeats the
    /// request command byte itself.
    static func replyType(_ requestCommand: UInt8) -> Int {
        switch requestCommand {
        case cmdBindIn: return 0xC039
        case cmdBindInAlt: return 0xC045
        default: return (Int(requestCommand) | 0xC000) + 1
        }
    }

    /// AES-128 ECB used as an OFB keystream: the IV is encrypted again for every 16 byte block and XORed onto the input.
    /// Encryption and decryption are the same operation.
    static func aesOFB(key: [UInt8], iv: [UInt8], input: [UInt8]) -> [UInt8]? {
        guard key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128 else { return nil }
        var block = iv
        var output = [UInt8]()
        output.reserveCapacity(input.count)
        for (index, byte) in input.enumerated() {
            if index % kCCBlockSizeAES128 == 0 {
                guard let next = encryptBlock(block, key: key) else { return nil }
                block = next
            }
            output.append(byte ^ block[index % kCCBlockSizeAES128])
        }
        return output
    }

    private static func encryptBlock(_ block: [UInt8], key: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        let capacity = output.count
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionECBMode),
            key, key.count,
            nil,
            block, block.count,
            &output, capacity,
            &moved
        )
        return status == kCCSuccess && moved == kCCBlockSizeAES128 ? output : nil
    }

    static func registeredIV(mac: [UInt8]) -> [UInt8]? {
        guard mac.count == 6 else { return nil }
        return mac + [UInt8](repeating: 0, count: kCCBlockSizeAES128 - mac.count)
    }

    /// Symmetric: applies the cipher's keystream. Nil when the cipher needs a MAC and has none.
    static func applyCipher(_ cipher: FrameCipher, mac: [UInt8]?, input: [UInt8]) -> [UInt8]? {
        switch cipher {
        case .plain:
            return input
        case .registeredV3:
            guard let mac, let iv = registeredIV(mac: mac) else { return nil }
            return aesOFB(key: authKey, iv: iv, input: input)
        case .aesOfbZero:
            return aesOFB(key: authKey, iv: zeroIV, input: input)
        case .rc4:
            return [UInt8](Sibionics2ProtocolCodec().encrypt(Data(input)))
        }
    }

    // MARK: - framing

    static func crc(_ bytes: [UInt8], count: Int) -> UInt8 {
        var sum: UInt8 = 0
        for byte in bytes.prefix(count) {
            sum &+= byte
        }
        return 0 &- sum
    }

    static func frame(_ command: UInt8, _ payload: [UInt8] = []) -> [UInt8] {
        let length = 2 + payload.count
        precondition(length <= 0xFF, "GS3 frame too long")
        var bytes = [UInt8(length), command] + payload
        bytes.append(crc(bytes, count: length))
        return bytes
    }

    /// Exactly one plaintext frame whose length byte and CRC agree with `plain`.
    static func isValidFrame(_ plain: [UInt8]) -> Bool {
        guard plain.count >= 3 else { return false }
        let length = Int(plain[0])
        guard length >= 2, length + 1 == plain.count else { return false }
        return crc(plain, count: length) == plain[length]
    }

    struct Decoded: Equatable {
        let cipher: FrameCipher
        let plain: [UInt8]
    }

    /// The order in which a notification is tried: plain, the session's current cipher, REGISTERED_V3, AES_OFB_ZERO, RC4.
    /// The first buffer that passes the length and CRC check wins.
    static func incomingOrder(current: FrameCipher) -> [FrameCipher] {
        var order: [FrameCipher] = []
        for cipher in [.plain, current, .registeredV3, .aesOfbZero, .rc4] where !order.contains(cipher) {
            order.append(cipher)
        }
        return order
    }

    static func decodeIncoming(_ raw: [UInt8], current: FrameCipher, mac: [UInt8]?) -> Decoded? {
        for cipher in incomingOrder(current: current) {
            guard let plain = applyCipher(cipher, mac: mac, input: raw) else { continue }
            if isValidFrame(plain) {
                return Decoded(cipher: cipher, plain: plain)
            }
        }
        return nil
    }

    /// Whether `raw` could be the start of a longer frame under some cipher: the decrypted length byte announces more bytes
    /// than have arrived. Used to hold a fragment until the rest of a split frame arrives.
    static func couldBeFramePrefix(_ raw: [UInt8], current: FrameCipher, mac: [UInt8]?) -> Bool {
        guard let head = raw.first else { return false }
        return incomingOrder(current: current).contains { cipher in
            guard let first = applyCipher(cipher, mac: mac, input: [head])?.first else { return false }
            return first >= 2 && Int(first) + 1 > raw.count
        }
    }

    // MARK: - request builders (plaintext, the session applies the frame cipher)

    static func buildAuthV3(mac: [UInt8], sessionKey: [UInt8] = SibionicsGs3Protocol.sessionKey) -> [UInt8] {
        frame(cmdAuthV3, [0x00] + mac + sessionKey + fixedNonce)
    }

    static func buildAuthV2(mac: [UInt8], sessionKey: [UInt8] = SibionicsGs3Protocol.sessionKey) -> [UInt8] {
        frame(cmdAuthV2, [0x00] + mac + sessionKey)
    }

    static func buildBindIn(unixSeconds: Int64) -> [UInt8] {
        frame(cmdBindIn, u32LE(unixSeconds) + fixedNonce)
    }

    static func buildSysInfo(_ subtype: UInt8) -> [UInt8] {
        frame(cmdSysInfo, [subtype])
    }

    static func buildIdBind(sequence: UInt8) -> [UInt8] {
        frame(cmdIdBind, [sequence] + fixedNonce)
    }

    static func buildActivate(unixSeconds: Int64) -> [UInt8] {
        frame(cmdActivate, u32LE(unixSeconds))
    }

    static func buildTime(unixSeconds: Int64) -> [UInt8] {
        frame(cmdTime, u32LE(unixSeconds))
    }

    static func buildGetDataV3(startIndex: Int) -> [UInt8] {
        frame(cmdGetDataV3, u16LE(startIndex) + [0, 0])
    }

    static func buildGetDataV2(startIndex: Int) -> [UInt8] {
        frame(cmdGetDataV2, u16LE(startIndex) + [0, 0])
    }

    /// `cursor == 0 ? 1 : cursor + 1`, kept inside the 16 bit request field.
    static func requestStartIndex(cursor: Int) -> Int {
        cursor <= 0 ? 1 : min(cursor + 1, 0xFFFF)
    }

    // MARK: - incoming frames

    struct Record: Equatable {
        let index: Int
        /// Glucose of the second lane (mmol/L x 10), used when the sensor speaks the V2 protocol.
        let glucoseX10: Int
        let trend: SibionicsGs3Trend
        /// Records between this one and the newest the sensor holds; 0 is current.
        let ageRecords: Int
        /// The 16 bytes of the record.
        let raw: [UInt8]

        var mmol: Double { Double(glucoseX10) / 10 }
        var mgdl: Double { mmol * SibionicsGs3Protocol.mgdlPerMmol }
        var isPlausible: Bool { glucoseX10 > 0 && mmol <= SibionicsGs3Protocol.maximumPlausibleMmol }

        // The fields of the V3 record, which the storage policy reads. `currentField` is still AES-layered.
        var temperatureField: Int { SibionicsGs3Protocol.u16(raw, at: 0) }
        var currentField: Int { SibionicsGs3Protocol.u16(raw, at: 4) }
        var displayField: Int { SibionicsGs3Protocol.u16(raw, at: 6) }
        /// 0 when the record may be forwarded.
        var presentCState: Int { Int(raw[10] >> 3) & 0x01 }
        /// 2 during warm-up, 1 for a normal record.
        var deliveryState: Int { Int(raw[11] >> 2) & 0x07 }
    }

    struct GlucosePage: Equatable {
        let command: UInt8
        let startIndex: Int
        /// The trailing 16 bit field (`last` in the vendor code).
        let trailer: Int
        let records: [Record]

        var isHistoryPage: Bool { command == SibionicsGs3Protocol.cmdDataHistory }
    }

    enum Message: Equatable, CustomStringConvertible {
        /// `04 <cmd> <result> <argument> CRC`, or the 10 byte BindIn form.
        case ack(command: UInt8, result: UInt8, argument: UInt8)
        case sysInfo(subtype: UInt8, payload: [UInt8])
        case glucosePage(GlucosePage)
        case unknown([UInt8])

        var description: String {
            switch self {
            case let .ack(command, result, argument):
                return "Ack(cmd=\(String(format: "0x%02X", command)), result=\(result), arg=\(argument))"
            case let .sysInfo(subtype, payload):
                return "SysInfo(subtype=\(subtype), payload=\(SibionicsGs3Protocol.hex(payload)))"
            case let .glucosePage(page):
                return "GlucosePage(cmd=\(String(format: "0x%02X", page.command)), start=\(page.startIndex), count=\(page.records.count), trailer=\(page.trailer))"
            case let .unknown(plain):
                return "Unknown(plain=\(SibionicsGs3Protocol.hex(plain)))"
            }
        }
    }

    struct ClockInfo: Equatable {
        let startover: Int
        let activationTimeSeconds: Int64
        let currentTimeSeconds: Int64
        let lastTimeSeconds: Int64
        let lastIndex: Int
    }

    /// Parses a SysInfo subtype 3 clock payload. The standard payload is 16 bytes; a 17+ byte form with a leading `0x03`
    /// sub-opcode is accepted too. A shorter payload is nil, so a truncated reply never fabricates an activation time of 0.
    static func parseClock(_ payload: [UInt8]) -> ClockInfo? {
        var data = payload
        if data.count >= 17 && data[0] == sysInfoV3Clock {
            data = Array(data.dropFirst())
        }
        guard data.count >= 16 else { return nil }
        return ClockInfo(
            startover: u16(data, at: 0),
            activationTimeSeconds: u32(data, at: 2),
            currentTimeSeconds: u32(data, at: 6),
            lastTimeSeconds: u32(data, at: 10),
            lastIndex: u16(data, at: 14)
        )
    }

    static func parse(_ plain: [UInt8]) -> Message {
        guard isValidFrame(plain) else { return .unknown(plain) }
        let command = plain[1]
        if (command == cmdDataLive || command == cmdDataHistory) && plain.count >= pageHeaderSize + 3 {
            let count = Int(plain[2])
            if plain.count == count * recordSize + 8 {
                return parsePage(plain, command: command, count: count)
            }
        }
        // a SysInfo request (0xF0) is answered as 0xF1 by the ACK rule; accept either
        if (command == cmdSysInfo || command == cmdSysInfo + 1) && plain.count >= 4 {
            return .sysInfo(subtype: plain[2], payload: Array(plain[3 ..< plain.count - 1]))
        }
        if plain.count == 5 || plain.count == 10 {
            return .ack(command: command, result: plain[2], argument: plain[3])
        }
        return .unknown(plain)
    }

    private static func parsePage(_ plain: [UInt8], command: UInt8, count: Int) -> Message {
        let start = u16(plain, at: 3)
        let trailer = u16(plain, at: pageHeaderSize + count * recordSize)
        var records = [Record]()
        records.reserveCapacity(count)
        for i in 0 ..< count {
            let base = pageHeaderSize + i * recordSize
            let glucoseBytes = [plain[base + recordGlucoseOffset], plain[base + recordGlucoseOffset + 1]]
            let glucose = aesOFB(key: glucoseKey, iv: zeroIV, input: glucoseBytes).map { u16($0, at: 0) } ?? 0
            records.append(Record(
                index: start + i,
                glucoseX10: glucose,
                trend: SibionicsGs3Trend(code: Int(plain[base + 10] & 0x07)),
                ageRecords: ageRecords(command: command, trailer: trailer, count: count, index: i),
                raw: Array(plain[base ..< base + recordSize])
            ))
        }
        return .glucosePage(GlucosePage(command: command, startIndex: start, trailer: trailer, records: records))
    }

    /// History pages (0x39): `(last + count - 1) - i`, the trailer counting the records the sensor holds beyond this page.
    /// Live pages (0x32) are current; a multi record live page is spaced back from its newest record, so its readings do not
    /// all land on the same minute.
    static func ageRecords(command: UInt8, trailer: Int, count: Int, index: Int) -> Int {
        command == cmdDataHistory ? (trailer + count - 1) - index : (count - 1) - index
    }

    /// The second AES layer of a glucose field (little endian).
    static func decryptGlucoseField(_ value: Int) -> Int {
        let bytes = [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
        guard let decoded = aesOFB(key: glucoseKey, iv: zeroIV, input: bytes) else { return 0 }
        return u16(decoded, at: 0)
    }

    // MARK: - helpers

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func u16(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    static func u32(_ bytes: [UInt8], at offset: Int) -> Int64 {
        Int64(bytes[offset]) | Int64(bytes[offset + 1]) << 8 | Int64(bytes[offset + 2]) << 16 | Int64(bytes[offset + 3]) << 24
    }

    private static func u16LE(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    private static func u32LE(_ value: Int64) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }
}

/// The protocol identity: a 6 byte MAC that goes into the auth packet and into the REGISTERED_V3 IV. It is read from the sensor,
/// never taken from the Bluetooth address (which iOS does not expose anyway): the Device Information Serial Number String
/// (0x2A25) first, then the advertisement (manufacturer data 0x55AA, or service data 0x5347). Without either there is no
/// handshake at all.
enum SibionicsGs3Identity {

    private static let macText = try? NSRegularExpression(
        pattern: "(?<![0-9A-Fa-f])((?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}|[0-9A-Fa-f]{12})(?![0-9A-Fa-f])"
    )

    /// The MAC in a Serial Number String value: `AA:BB:CC:DD:EE:FF`, `AA-BB-...`, or twelve hex digits standing on their own,
    /// possibly inside a longer label. A value of exactly six non-text bytes is taken as the MAC itself.
    static func macFromSerialNumber(_ value: [UInt8]?) -> [UInt8]? {
        guard let value, !value.isEmpty else { return nil }
        // trim the control characters and spaces from both ends, the way the reference does
        var bytes = value[...]
        while let first = bytes.first, first <= 0x20 { bytes = bytes.dropFirst() }
        while let last = bytes.last, last <= 0x20 { bytes = bytes.dropLast() }
        let printable = !bytes.isEmpty && bytes.allSatisfy { $0 >= 0x20 && $0 <= 0x7E }
        if printable {
            let text = String(decoding: bytes, as: UTF8.self)
            let range = NSRange(text.startIndex..., in: text)
            guard let match = macText?.firstMatch(in: text, range: range),
                  let found = Range(match.range, in: text) else { return nil }
            let digits = text[found].filter { $0 != ":" && $0 != "-" }
            return usable(bytesFromHex(String(digits)))
        }
        return value.count == 6 ? usable(value) : nil
    }

    /// The first six bytes of the manufacturer payload of company 0x55AA, else of the service data. iOS puts the company id in
    /// front of the manufacturer data (`AA 55`), which Android strips.
    static func macFromAdvertisement(manufacturerData: [UInt8]?, serviceData: [UInt8]?) -> [UInt8]? {
        var candidates: [[UInt8]] = []
        if let manufacturerData, manufacturerData.count >= 2,
           Int(manufacturerData[0]) | Int(manufacturerData[1]) << 8 == Int(SibionicsGs3Protocol.manufacturerID) {
            candidates.append(Array(manufacturerData.dropFirst(2)))
        }
        if let serviceData {
            candidates.append(serviceData)
        }
        for payload in candidates where payload.count >= 6 {
            if let mac = usable(Array(payload.prefix(6))) {
                return mac
            }
        }
        return nil
    }

    static func format(_ mac: [UInt8]) -> String {
        mac.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    private static func usable(_ mac: [UInt8]?) -> [UInt8]? {
        guard let mac, mac.count == 6, mac.contains(where: { $0 != 0 }), mac.contains(where: { $0 != 0xFF }) else { return nil }
        return mac
    }

    private static func bytesFromHex(_ hex: String) -> [UInt8]? {
        let characters = Array(hex)
        guard characters.count == 12 else { return nil }
        var bytes = [UInt8]()
        for offset in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(characters[offset ..< offset + 2]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }
}
