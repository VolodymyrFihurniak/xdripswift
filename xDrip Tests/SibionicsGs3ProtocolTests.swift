//
//  SibionicsGs3ProtocolTests.swift
//  xdripTests
//
//  The GS3 China wire protocol and identity. Expected values come from Glucy's own tests and from
//  `tools/sibionics_gs3_reference/run.py`, which runs Glucy's unchanged Kotlin on the JVM. Nothing here talks to a
//  real sensor and the driver was never tried on one.
//

import XCTest
@testable import xdrip

/// Frames the way the tests (and the reference's tests) build them.
enum SibionicsGs3TestFrames {

    static func bytes(_ hex: String) -> [UInt8] {
        hex.split(separator: " ").map { UInt8($0, radix: 16)! }
    }

    static func le16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    /// One 16 byte record. `current` is given in plain mmol/L x10 and layered the way the sensor sends it
    /// (keystream `FC 2C`), `display` 0xFF01 means "no value of the sensor".
    static func record(
        current: Int,
        display: Int = 0xFF01,
        deliveryState: Int = 1,
        presentCState: Int = 0,
        temperature: Int = 350,
        trend: Int = 2
    ) -> [UInt8] {
        var out = le16(temperature) + le16(10073) + le16(current ^ 0x2CFC) + le16(display) + le16(0x2CFC)
        out.append(UInt8(trend | (presentCState << 3)))
        out.append(UInt8((deliveryState << 2) | (1 << 5)))
        out += le16(10990) + le16(11106)
        return out
    }

    /// A glucose page frame around 16 byte records.
    static func pageFrame(command: UInt8, start: Int, trailer: Int, records: [[UInt8]]) -> [UInt8] {
        var payload = [UInt8(records.count)] + le16(start)
        records.forEach { payload += $0 }
        payload += le16(trailer)
        return SibionicsGs3Protocol.frame(command, payload)
    }

    /// The reference tests' page: only the glucose, trend and `re_voltage` bytes of each record are set.
    static func referencePage(
        command: UInt8,
        start: Int,
        trailer: Int,
        glucoseX10: [Int],
        trendFlags: UInt8 = 0x20,
        v3Flags: UInt8 = 0x05
    ) -> [UInt8] {
        let records: [[UInt8]] = glucoseX10.map { value in
            var record = [UInt8](repeating: 0, count: 16)
            let layered = SibionicsGs3Protocol.aesOFB(
                key: SibionicsGs3Protocol.glucoseKey,
                iv: [UInt8](repeating: 0, count: 16),
                input: le16(value)
            )!
            record[4] = layered[0]
            record[5] = layered[1]
            record[10] = v3Flags
            record[14] = trendFlags
            return record
        }
        return pageFrame(command: command, start: start, trailer: trailer, records: records)
    }

    static func page(_ frame: [UInt8], file: StaticString = #filePath, line: UInt = #line) throws -> SibionicsGs3Protocol.GlucosePage {
        var found: SibionicsGs3Protocol.GlucosePage?
        if case let .glucosePage(page) = SibionicsGs3Protocol.parse(frame) {
            found = page
        }
        return try XCTUnwrap(found, "not a glucose page", file: file, line: line)
    }
}

final class SibionicsGs3ProtocolTests: XCTestCase {

    private typealias Frames = SibionicsGs3TestFrames

    private let mac = SibionicsGs3TestFrames.bytes("C1 02 03 A4 B5 F6")

    // MARK: - requests

    func testSysInfoFramesMatchTheVendorsBytes() {
        // the vendor hardcodes these; they pin the CRC rule (-sum & 0xFF) and the framing
        XCTAssertEqual(SibionicsGs3Protocol.buildSysInfo(15), Frames.bytes("03 F0 0F FE"))
        XCTAssertEqual(SibionicsGs3Protocol.buildSysInfo(1), Frames.bytes("03 F0 01 0C"))
        XCTAssertEqual(SibionicsGs3Protocol.buildSysInfo(7), Frames.bytes("03 F0 07 06"))
    }

    func testAuthFramesCarryTheMacTheSessionKeyAndTheFixedNonce() {
        XCTAssertEqual(SibionicsGs3Protocol.sessionKey, Array("GKSHGDU0TYA456G4".utf8))

        let v3 = SibionicsGs3Protocol.buildAuthV3(mac: mac)
        XCTAssertEqual(v3, Frames.bytes("25 E2 00 C1 02 03 A4 B5 F6 47 4B 53 48 47 44 55 30 54 59 41 34 35 36 47 34 1C 7C 8B DB 4E 02 00 00 00 00 00 00 51"))
        XCTAssertTrue(SibionicsGs3Protocol.isValidFrame(v3))

        let v2 = SibionicsGs3Protocol.buildAuthV2(mac: mac)
        XCTAssertEqual(v2, Frames.bytes("19 01 00 C1 02 03 A4 B5 F6 47 4B 53 48 47 44 55 30 54 59 41 34 35 36 47 34 8C"))
        XCTAssertTrue(SibionicsGs3Protocol.isValidFrame(v2))
    }

    func testEveryCipherPutsTheReferenceBytesOnAir() {
        let v3 = SibionicsGs3Protocol.buildAuthV3(mac: mac)
        XCTAssertEqual(SibionicsGs3Protocol.applyCipher(.plain, mac: mac, input: v3), v3)
        XCTAssertEqual(
            SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: v3),
            Frames.bytes("F1 31 9D 54 6E ED 5E 18 EF 5B 8A 89 59 CD 5F D9 79 15 0D D4 32 1C D5 72 F2 FD CB 26 5A 89 D3 1C 09 23 08 3C D2 C6")
        )
        XCTAssertEqual(
            SibionicsGs3Protocol.applyCipher(.aesOfbZero, mac: mac, input: v3),
            Frames.bytes("6F B4 01 18 EE 6B 92 80 50 42 CB BB 60 49 6B 51 DD 50 8F 55 54 6C 09 06 FA 51 97 B2 07 39 D5 6D BA 2E 69 13 FD 02")
        )
        XCTAssertEqual(
            SibionicsGs3Protocol.applyCipher(.rc4, mac: mac, input: v3),
            Frames.bytes("02 15 6F 18 0A 70 FC 69 4B C6 CD 50 47 F0 42 D9 B2 E7 BD 0D 16 B1 57 F1 4A 16 86 22 17 F4 A5 EC 65 C2 00 20 FF 83")
        )
        XCTAssertEqual(
            SibionicsGs3Protocol.applyCipher(.rc4, mac: mac, input: SibionicsGs3Protocol.buildAuthV2(mac: mac)),
            Frames.bytes("3E F6 6F 18 0A 70 FC 69 4B C6 CD 50 47 F0 42 D9 B2 E7 BD 0D 16 B1 57 F1 4A 86")
        )
    }

    func testKeystreamsMatchTheReference() {
        let data = (0 ..< 53).map { UInt8(($0 * 7 + 3) & 0xFF) }
        XCTAssertEqual(
            SibionicsGs3Protocol.aesOFB(key: SibionicsGs3Protocol.authKey, iv: SibionicsGs3Protocol.registeredIV(mac: mac)!, input: data),
            Frames.bytes("D7 D9 8C 8D 73 C8 D7 99 22 5E 88 8A 46 D4 7E E0 3A 3B D5 1D 89 BF 7E 91 6D 53 0E 6D 46 09 04 C0 EA C9 F9 C4 2D 91 30 1C 35 D5 7F 82 AA 8D 48 2F 18 72 90 40 47")
        )
        // the glucose layer of the records, used with a zero IV
        XCTAssertEqual(
            SibionicsGs3Protocol.aesOFB(key: SibionicsGs3Protocol.glucoseKey, iv: [UInt8](repeating: 0, count: 16), input: [0, 0]),
            Frames.bytes("FC 2C")
        )
        XCTAssertEqual(SibionicsGs3Protocol.registeredIV(mac: mac), mac + [UInt8](repeating: 0, count: 10))
        XCTAssertNil(SibionicsGs3Protocol.registeredIV(mac: [1, 2, 3]))
    }

    func testBindIdActivateTimeAndDataRequestLayouts() {
        let time: Int64 = 0x6543_2101
        XCTAssertEqual(SibionicsGs3Protocol.buildBindIn(unixSeconds: time),
                       Frames.bytes("12 35 01 21 43 65 1C 7C 8B DB 4E 02 00 00 00 00 00 00 A1"))
        XCTAssertEqual(SibionicsGs3Protocol.buildIdBind(sequence: 1),
                       Frames.bytes("0F 13 01 1C 7C 8B DB 4E 02 00 00 00 00 00 00 8F"))
        XCTAssertEqual(SibionicsGs3Protocol.buildIdBind(sequence: 2)[2], 2)
        XCTAssertEqual(SibionicsGs3Protocol.buildActivate(unixSeconds: time), Frames.bytes("06 0F 01 21 43 65 21"))
        XCTAssertEqual(SibionicsGs3Protocol.buildTime(unixSeconds: time), Frames.bytes("06 03 01 21 43 65 2D"))
        XCTAssertEqual(SibionicsGs3Protocol.buildGetDataV3(startIndex: 0x1234), Frames.bytes("06 39 34 12 00 00 7B"))
        XCTAssertEqual(SibionicsGs3Protocol.buildGetDataV2(startIndex: 0x1234), Frames.bytes("06 14 34 12 00 00 A0"))
    }

    func testReplyTypesOfTheRequestCommands() {
        let expected: [UInt8: Int] = [
            0x00: 0xC001, 0x01: 0xC002, 0xE2: 0xC0E3, 0x03: 0xC004, 0x0F: 0xC010,
            0x13: 0xC014, 0x14: 0xC015, 0x35: 0xC039, 0x38: 0xC045, 0x39: 0xC03A
        ]
        for (command, replyType) in expected {
            XCTAssertEqual(SibionicsGs3Protocol.replyType(command), replyType, "command \(command)")
        }
    }

    func testDataRequestStartsAfterTheCursor() {
        XCTAssertEqual(SibionicsGs3Protocol.requestStartIndex(cursor: 0), 1)
        XCTAssertEqual(SibionicsGs3Protocol.requestStartIndex(cursor: 42), 43)
        XCTAssertEqual(SibionicsGs3Protocol.requestStartIndex(cursor: 0xFFFF), 0xFFFF)
    }

    // MARK: - ciphers and frames

    func testEveryCipherRoundTripsAndIsRecognisedOnTheWayIn() {
        let plain = SibionicsGs3Protocol.frame(0xE3, [0, 0])
        for cipher in [SibionicsGs3Protocol.FrameCipher.plain, .registeredV3, .aesOfbZero, .rc4] {
            let wire = SibionicsGs3Protocol.applyCipher(cipher, mac: mac, input: plain)!
            XCTAssertEqual(SibionicsGs3Protocol.applyCipher(cipher, mac: mac, input: wire), plain, cipher.rawValue)
            XCTAssertEqual(SibionicsGs3Protocol.decodeIncoming(wire, current: .registeredV3, mac: mac)?.plain, plain, cipher.rawValue)
        }
    }

    func testTheRegisteredCipherNeedsTheIdentity() {
        XCTAssertNil(SibionicsGs3Protocol.applyCipher(.registeredV3, mac: nil, input: [1, 2]))
    }

    func testIncomingOrderTriesPlainThenTheCurrentCipher() {
        XCTAssertEqual(SibionicsGs3Protocol.incomingOrder(current: .rc4), [.plain, .rc4, .registeredV3, .aesOfbZero])
        XCTAssertEqual(SibionicsGs3Protocol.incomingOrder(current: .registeredV3), [.plain, .registeredV3, .aesOfbZero, .rc4])
    }

    func testFrameValidationNeedsTheExactLengthAndCrc() {
        let good = SibionicsGs3Protocol.frame(0xE3, [0, 0])
        XCTAssertTrue(SibionicsGs3Protocol.isValidFrame(good))
        XCTAssertFalse(SibionicsGs3Protocol.isValidFrame(good + [0]))
        XCTAssertFalse(SibionicsGs3Protocol.isValidFrame(Array(good.dropLast())))
        var broken = good
        broken[2] = 1
        XCTAssertFalse(SibionicsGs3Protocol.isValidFrame(broken))
    }

    func testASplitFrameIsRecognisedAsAPrefix() {
        let frame = SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: Frames.referencePage(command: 0x39, start: 1, trailer: 0, glucoseX10: [50, 51]))!
        let head = Array(frame.prefix(20))
        XCTAssertNil(SibionicsGs3Protocol.decodeIncoming(head, current: .registeredV3, mac: mac))
        XCTAssertTrue(SibionicsGs3Protocol.couldBeFramePrefix(head, current: .registeredV3, mac: mac))
    }

    // MARK: - replies

    func testAcksRepeatTheRequestCommand() {
        // hardware trace of the reference (SIBI:AAA263101PZ6): 04 E2 01 00 19
        XCTAssertEqual(SibionicsGs3Protocol.frame(0xE2, [1, 0]), Frames.bytes("04 E2 01 00 19"))
        XCTAssertEqual(SibionicsGs3Protocol.parse(SibionicsGs3Protocol.frame(0xE2, [1, 0])), .ack(command: 0xE2, result: 1, argument: 0))

        let bindIn = SibionicsGs3Protocol.frame(0x35, Frames.bytes("01 00 44 33 22 11 3C"))
        XCTAssertEqual(bindIn.count, 10)
        XCTAssertEqual(SibionicsGs3Protocol.parse(bindIn), .ack(command: 0x35, result: 1, argument: 0))
    }

    func testSysInfoRepliesCarryTheirSubtype() {
        let reply = SibionicsGs3Protocol.parse(SibionicsGs3Protocol.frame(0xF0, Frames.bytes("0F AA BB")))
        XCTAssertEqual(reply, .sysInfo(subtype: 15, payload: Frames.bytes("AA BB")))
        XCTAssertTrue(reply.description.contains("AA BB"))

        // a request (0xF0) is answered as 0xF1 by the ACK rule; either is accepted
        let f1 = SibionicsGs3Protocol.parse(SibionicsGs3Protocol.frame(0xF1, Frames.bytes("0F 01")))
        XCTAssertEqual(f1, .sysInfo(subtype: 15, payload: Frames.bytes("01")))

        let unknown = SibionicsGs3Protocol.Message.unknown(Frames.bytes("DE AD BE EF"))
        XCTAssertTrue(unknown.description.contains("DE AD BE EF"))
    }

    func testClockPayloadStandardPrefixedAndTruncated() {
        let standard = Frames.bytes("02 00 10 20 30 65 20 20 30 65 18 20 30 65 34 01")
        let clock = SibionicsGs3Protocol.parseClock(standard)
        XCTAssertEqual(clock, SibionicsGs3Protocol.ClockInfo(
            startover: 2,
            activationTimeSeconds: 0x6530_2010,
            currentTimeSeconds: 0x6530_2020,
            lastTimeSeconds: 0x6530_2018,
            lastIndex: 0x0134
        ))
        XCTAssertEqual(SibionicsGs3Protocol.parseClock([0x03] + standard), clock)
        XCTAssertNil(SibionicsGs3Protocol.parseClock(Array(standard.prefix(15))))
    }

    // MARK: - glucose pages

    func testHistoryPageDecodesGlucoseIndicesAgesAndTrend() throws {
        // captured pages carry 0x61 at byte 14 and the V3 trend in byte 10 & 7
        let frame = Frames.referencePage(command: 0x39, start: 100, trailer: 3, glucoseX10: [56, 61, 123], trendFlags: 0x61)
        XCTAssertEqual(frame.count, 3 * 16 + 8)
        let page = try Frames.page(frame)
        XCTAssertTrue(page.isHistoryPage)
        XCTAssertEqual(page.startIndex, 100)
        XCTAssertEqual(page.trailer, 3)
        XCTAssertEqual(page.records.map(\.index), [100, 101, 102])
        XCTAssertEqual(page.records.map(\.glucoseX10), [56, 61, 123])
        // (last + count - 1) - i
        XCTAssertEqual(page.records.map(\.ageRecords), [5, 4, 3])
        XCTAssertEqual(page.records.first?.trend, .notDetermined)
        XCTAssertEqual(try XCTUnwrap(page.records.last).mgdl, 12.3 * 18, accuracy: 0.001)
    }

    func testTrendCodesOfByteTen() {
        let expected: [SibionicsGs3Trend] = [.fallingRapidly, .falling, .stable, .rising, .risingRapidly, .notDetermined]
        XCTAssertEqual((0 ... 5).map { SibionicsGs3Trend(code: $0) }, expected)
    }

    func testCapturedRecordsOfAWarmedUpSensor() throws {
        // records of SIBI:AAA263101PZ6 (idx 600, 696, 705, 707, 708), decoded by the reference
        let captured: [(command: UInt8, index: Int, raw: String, current: Int, display: Int, trend: SibionicsGs3Trend)] = [
            (0x39, 600, "CA 2D 75 27 D1 2C 36 00 CA 2C 02 04 BD 2A 61 2B", 45, 54, .stable),
            (0x39, 696, "B6 2D 77 27 BC 2C 01 FF C6 2C 00 04 C4 2A 61 2B", 64, 65281, .fallingRapidly),
            (0x39, 705, "B0 2D 77 27 C5 2C 37 00 CB 2C 01 04 CD 2A 61 2B", 57, 55, .falling),
            (0x39, 707, "B2 2D 70 27 BD 2C 01 FF CB 2C 01 04 D6 2A 61 2B", 65, 65281, .falling),
            (0x32, 708, "B3 2D 75 27 BC 2C 01 FF CB 2C 01 04 D6 2A 61 2B", 64, 65281, .falling)
        ]
        for sample in captured {
            let frame = Frames.pageFrame(command: sample.command, start: sample.index, trailer: 0, records: [Frames.bytes(sample.raw)])
            let record = try XCTUnwrap(Frames.page(frame).records.first)
            XCTAssertEqual(record.index, sample.index)
            XCTAssertEqual(record.glucoseX10, sample.current, "index \(sample.index)")
            XCTAssertEqual(SibionicsGs3Protocol.decryptGlucoseField(record.currentField), sample.current, "index \(sample.index)")
            XCTAssertEqual(record.displayField, sample.display, "index \(sample.index)")
            XCTAssertEqual(record.trend, sample.trend, "index \(sample.index)")
            XCTAssertEqual(record.presentCState, 0)
            XCTAssertEqual(record.deliveryState, 1)
        }
    }

    func testLivePageIsCurrentAndALongerOneCountsBackFromItsNewestRecord() throws {
        let page = try Frames.page(Frames.referencePage(command: 0x32, start: 9, trailer: 0, glucoseX10: [70]))
        XCTAssertFalse(page.isHistoryPage)
        XCTAssertEqual(page.records.first?.ageRecords, 0)
        XCTAssertEqual((0 ..< 3).map { SibionicsGs3Protocol.ageRecords(command: 0x32, trailer: 0, count: 3, index: $0) }, [2, 1, 0])
    }

    func testEmptyPageAndTheAckSizedHistoryFrame() throws {
        let empty = try Frames.page(Frames.referencePage(command: 0x39, start: 1, trailer: 0, glucoseX10: []))
        XCTAssertTrue(empty.records.isEmpty)
        // a 0x39 frame of ACK size is the answer to GetData, not data
        XCTAssertEqual(SibionicsGs3Protocol.parse(SibionicsGs3Protocol.frame(0x39, [1, 0])), .ack(command: 0x39, result: 1, argument: 0))
    }

    func testGlucoseBytesCarryTheirOwnLayer() throws {
        let frame = Frames.referencePage(command: 0x32, start: 1, trailer: 0, glucoseX10: [0x0102])
        XCTAssertNotEqual(Int(frame[9]) | Int(frame[10]) << 8, 0x0102)
        XCTAssertEqual(try Frames.page(frame).records.first?.glucoseX10, 0x0102)
    }

    func testImplausibleValuesAreFlagged() throws {
        let page = try Frames.page(Frames.referencePage(command: 0x32, start: 1, trailer: 0, glucoseX10: [0, 501, 500]))
        XCTAssertEqual(page.records.map(\.isPlausible), [false, false, true])
    }

    // MARK: - identity

    private let expectedMac = SibionicsGs3TestFrames.bytes("AA BB CC 0D 0E 0F")

    private func serial(_ text: String) -> [UInt8]? {
        SibionicsGs3Identity.macFromSerialNumber(Array(text.utf8))
    }

    func testSerialNumberStringForms() {
        XCTAssertEqual(serial("AA:BB:CC:0D:0E:0F"), expectedMac)
        XCTAssertEqual(serial("aa-bb-cc-0d-0e-0f"), expectedMac)
        XCTAssertEqual(serial("AABBCC0D0E0F"), expectedMac)
        XCTAssertEqual(serial("GS3 AABBCC0D0E0F\0"), expectedMac)
    }

    func testALongerHexRunIsNotAMac() {
        XCTAssertNil(serial("0123456789ABCDEF"))
        XCTAssertNil(serial("GS3-0001"))
    }

    func testSixBinaryBytesAreTheMacItself() {
        let binary = Frames.bytes("01 92 F3 04 85 06")
        XCTAssertEqual(SibionicsGs3Identity.macFromSerialNumber(binary), binary)
    }

    func testPlaceholderIdentitiesAreRefused() {
        XCTAssertNil(serial("00:00:00:00:00:00"))
        XCTAssertNil(serial("FFFFFFFFFFFF"))
        XCTAssertNil(SibionicsGs3Identity.macFromSerialNumber([]))
        XCTAssertNil(SibionicsGs3Identity.macFromSerialNumber(nil))
    }

    func testAdvertisementPrefersManufacturerDataThenServiceData() {
        // iOS keeps the company id (0x55AA, little endian) in front of the manufacturer data
        let manufacturer = [0xAA, 0x55] + expectedMac + [0x99, 0x98]
        let service = Frames.bytes("01 02 03 04 05 06")
        XCTAssertEqual(SibionicsGs3Identity.macFromAdvertisement(manufacturerData: manufacturer, serviceData: service), expectedMac)
        XCTAssertEqual(SibionicsGs3Identity.macFromAdvertisement(manufacturerData: [0xAA, 0x55, 1, 2], serviceData: service), service)
        // another company's manufacturer data is not an identity
        XCTAssertEqual(SibionicsGs3Identity.macFromAdvertisement(manufacturerData: [0x4C, 0x00] + expectedMac, serviceData: service), service)
        XCTAssertEqual(SibionicsGs3Identity.macFromAdvertisement(manufacturerData: nil, serviceData: service), service)
        XCTAssertNil(SibionicsGs3Identity.macFromAdvertisement(manufacturerData: nil, serviceData: [1, 2, 3]))
    }

    func testFormattedMacReadsBack() {
        XCTAssertEqual(SibionicsGs3Identity.format(expectedMac), "AA:BB:CC:0D:0E:0F")
        XCTAssertEqual(serial(SibionicsGs3Identity.format(expectedMac)), expectedMac)
    }
}
