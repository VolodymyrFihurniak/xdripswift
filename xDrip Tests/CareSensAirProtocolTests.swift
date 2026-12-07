//
//  CareSensAirProtocolTests.swift
//  xdripTests
//
//  Expected values: the frame vectors are the ones JugglucoNG's own JVM tests (`drivers/caresens`
//  CareSensAirProtocolTests / CareSensAirInfoAssemblerTests) check, the AES-256-CBC authentication payloads were
//  recomputed with the OpenSSL command line, and the checksums with Python (`binascii.crc_hqx`, `zlib.crc32`).
//  Never compared with a real sensor.
//

import XCTest
@testable import xdrip

enum CareSensAirTestSupport {

    static func bytes(_ hex: String) -> [UInt8] {
        var result = [UInt8]()
        let characters = Array(hex)
        var index = 0
        while index + 1 < characters.count {
            result.append(UInt8(String(characters[index...index + 1]), radix: 16) ?? 0)
            index += 2
        }
        return result
    }

    static func hex(_ bytes: [UInt8]) -> String {
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// An 84-byte raw record frame as the transmitter sends it.
    static func record(sequence: Int, timestamp: Int64, deviceError: Int = 0, battery: Int = 3700, samples: [Int]? = nil) -> [UInt8] {
        var frame = [UInt8](repeating: 0, count: 84)
        frame[0] = 0xC5
        frame[1] = 0x01
        frame[2] = UInt8(truncatingIfNeeded: deviceError)
        put32(&frame, 12, Int64(sequence))
        put32(&frame, 16, timestamp)
        frame[20] = UInt8(battery & 0xFF)
        frame[21] = UInt8((battery >> 8) & 0xFF)
        // 36.52 degrees = 3652 hundredths = 0x0E44
        frame[22] = 0x44
        frame[23] = 0x0E
        for index in 0..<30 {
            let value = samples?[index] ?? (4000 + index)
            frame[24 + 2 * index] = UInt8(value & 0xFF)
            frame[25 + 2 * index] = UInt8((value >> 8) & 0xFF)
        }
        return frame
    }

    static func put32(_ frame: inout [UInt8], _ offset: Int, _ value: Int64) {
        for k in 0..<4 {
            frame[offset + k] = UInt8((value >> (8 * Int64(k))) & 0xFF)
        }
    }
}

final class CareSensAirChecksumTests: XCTestCase {

    func testCRC16IsCCITTFalse() {
        // standard check value of CRC-16/CCITT-FALSE, then values from Python's binascii.crc_hqx(data, 0xFFFF)
        XCTAssertEqual(CareSensAirChecksum.crc16(Array("123456789".utf8)), 0x29B1)
        XCTAssertEqual(CareSensAirChecksum.crc16([]), 0xFFFF)
        XCTAssertEqual(CareSensAirChecksum.crc16((0..<50).map { UInt8($0) }), 0x8EEC)
    }

    func testCRC16OfAPrefixOnly() {
        let bytes = Array("123456789".utf8) + [0xAA, 0xBB]
        XCTAssertEqual(CareSensAirChecksum.crc16(bytes, length: 9), 0x29B1)
    }

    func testCRC32IsTheZlibPolynomial() {
        XCTAssertEqual(CareSensAirChecksum.crc32(Array("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CareSensAirChecksum.crc32((0..<50).map { UInt8($0) }), 0xB50C_79FF)
        XCTAssertEqual(CareSensAirChecksum.crc32([]), 0)
    }
}

final class CareSensAirProtocolTests: XCTestCase {

    private typealias Support = CareSensAirTestSupport

    private func version(_ text: String) -> CareSensAirVersion {
        return CareSensAirVersion.parse(text)
    }

    func testVersionComparisonsUseNumericComponents() {
        XCTAssertTrue(version("1.10") > CareSensAirVersion.v1_5)
        XCTAssertTrue(version("1.3.9") < CareSensAirVersion.v1_4)
        XCTAssertEqual(version("1.5.0.0").compare(to: CareSensAirVersion.v1_5), 0)
        XCTAssertTrue(version("500.300.1.10") > version("500.300.1.9"))
        // not numeric: the legacy text comparison
        XCTAssertTrue(version("1.5-beta") > CareSensAirVersion.v1_5)
        XCTAssertTrue(version("") < CareSensAirVersion.v1_3)
    }

    func testAuthenticationMatchesLegacyPayloadAndIndependentAesVectors() {
        XCTAssertEqual(Support.hex(CareSensAirProtocol.authentication(software: version("1.3"), transmitterSerial: "SYNTHETIC123")!),
                       "c001102700000000010000")
        // AES-256-CBC bytes generated with OpenSSL (key, IV = last six + last six + last four characters)
        XCTAssertEqual(Support.hex(CareSensAirProtocol.authentication(software: version("1.4"), transmitterSerial: "SYNTHETIC123")!),
                       "c001bb64c411b1e7681a23bf540c154ae6ad")
        XCTAssertEqual(Support.hex(CareSensAirProtocol.authentication(software: version("1.10"), transmitterSerial: "SYNTHETIC-TX-000123")!),
                       "c00170bbb73cf89f6f48cdec6f0cb31eeb42")
        XCTAssertNil(CareSensAirProtocol.authentication(software: version("1.4"), transmitterSerial: "12345"))
        XCTAssertNil(CareSensAirProtocol.authentication(software: version("1.4"), transmitterSerial: "SYNTHETICé23"))
    }

    func testCommandFramesPreserveOpcodesAndUnsignedLittleEndianValues() {
        XCTAssertEqual(Support.hex(CareSensAirProtocol.requestStartInfo()), "c00200000000")
        XCTAssertEqual(Support.hex(CareSensAirProtocol.requestFactoryInfo()), "c201")
        XCTAssertEqual(Support.hex(CareSensAirProtocol.syncTime(unixSeconds: 0xFEDC_BA98)!), "c30298badcfe")
        XCTAssertEqual(Support.hex(CareSensAirProtocol.requestRecords(lastProcessedSequence: 0xFFFF_FFFF)!), "c401ffffffff")
        XCTAssertEqual(Support.hex(CareSensAirProtocol.requestRecordCount()), "c501")
        XCTAssertNil(CareSensAirProtocol.requestRecords(lastProcessedSequence: -1))
        XCTAssertNil(CareSensAirProtocol.syncTime(unixSeconds: 0x1_0000_0000))
    }

    func testRegistrationRequiresZeroStatusAndMatchingAppId() {
        let prefix = Support.bytes("c0036373616972") + [UInt8](repeating: 0, count: 27)
        XCTAssertEqual(CareSensAirProtocol.registerApp(unusedSensor: true), prefix + [1])
        var frame = CareSensAirProtocol.registerApp(unusedSensor: false)
        XCTAssertEqual(frame, prefix + [0])
        XCTAssertEqual(CareSensAirProtocol.parseRegistration(frame)?.accepted, true)
        frame[2] = UInt8(ascii: "x")
        XCTAssertEqual(CareSensAirProtocol.parseRegistration(frame)?.accepted, false)
        frame[2] = UInt8(ascii: "c")
        frame[34] = 0xFF
        let failure = CareSensAirProtocol.parseRegistration(frame)
        XCTAssertEqual(failure?.accepted, false)
        XCTAssertEqual(failure?.statusCode, 255)
        XCTAssertNil(CareSensAirProtocol.parseRegistration(Array(frame.prefix(34))))
    }

    func testApplicationInfoReadsUnsignedFieldsAndKeepsMissingChecksUnknown() {
        let base = Support.bytes("c00198badcfeffffffff1e50c3")
        let expected = CareSensAirProtocol.ApplicationInfo(deviceTimeSeconds: 0xFEDC_BA98, userId: 0xFFFF_FFFF, dataCountPerSet: 30,
                                                           adcInterval: 50000, qcResult: nil, keyCheckResult: nil)
        XCTAssertEqual(CareSensAirProtocol.parseApplicationInfo(base, software: version("1.5")), expected)
        var modern = base + [UInt8](repeating: 0, count: 32 - base.count)
        modern[30] = 16
        modern[31] = 0
        XCTAssertEqual(CareSensAirProtocol.parseApplicationInfo(modern, software: version("1.4")), expected)
        var withChecks = expected
        withChecks.qcResult = 16
        withChecks.keyCheckResult = 0
        XCTAssertEqual(CareSensAirProtocol.parseApplicationInfo(modern, software: version("1.10")), withChecks)
        XCTAssertEqual(CareSensAirProtocol.parseApplicationInfo(Array(modern.prefix(31)), software: version("1.5")), expected)
        XCTAssertNil(CareSensAirProtocol.parseApplicationInfo(Array(base.prefix(12)), software: version("1.4")))
    }

    func testStartInfoUsesFirmwareSpecificNumberEncoding() {
        let expected = CareSensAirProtocol.StartInfo(eapp: 0.125, vref: 1.5, elapsedSeconds: 0xFEDC_BA98)
        let fixed = Support.bytes("c002d0121300c0e1e40098badcfe")
        let floats = Support.bytes("c0020000003e0000c03f98badcfe")
        XCTAssertEqual(CareSensAirProtocol.parseStartInfo(fixed, software: version("1.2")), expected)
        XCTAssertEqual(CareSensAirProtocol.parseStartInfo(floats, software: version("1.3")), expected)
        XCTAssertNil(CareSensAirProtocol.parseStartInfo(Array(floats.prefix(13)), software: version("1.3")))
        XCTAssertEqual(CareSensAirProtocol.parseStartInfo(Support.bytes("c0020000c07f0000c03f98badcfe"), software: version("1.3"))?.eapp.isNaN, true)
    }

    func testRecordCountAndMeasurementUseDistinctFrames() {
        XCTAssertEqual(CareSensAirProtocol.parseRecordCount(Support.bytes("c401ffff")), 65535)
        XCTAssertEqual(CareSensAirProtocol.parseRecordCount(Support.bytes("c40100001234")), 0)
        XCTAssertNil(CareSensAirProtocol.parseRecordCount(Support.bytes("c401ff")))
        XCTAssertNil(CareSensAirProtocol.parseRecordCount(Support.bytes("c5010100")))

        var frame = Support.bytes(
            "c501feffefcdab89ffffffff0100008098badcfe01ff5b0e" +
            "00000100020003000400050006000700080009000a000b000c000d000e000f00" +
            "10001100120013001400150016001700180019001a001b001c00ffff")
        XCTAssertEqual(frame.count, 84)
        let reading = CareSensAirProtocol.parseRecord(frame)
        XCTAssertEqual(reading?.deviceError, -2)
        XCTAssertEqual(reading?.rCount, 255)
        XCTAssertEqual(reading?.aCount, 0x89AB_CDEF)
        XCTAssertEqual(reading?.misc, 0xFFFF_FFFF)
        XCTAssertEqual(reading?.sequence, 0x8000_0001)
        XCTAssertEqual(reading?.sensorTimestampSeconds, 0xFEDC_BA98)
        XCTAssertEqual(reading?.batteryRaw, 0xFF01)
        XCTAssertEqual(reading?.temperatureCelsius, 36.75)
        XCTAssertEqual(reading?.samples, Array(0...28) + [65535])
        XCTAssertNil(CareSensAirProtocol.parseRecordCount(frame))
        XCTAssertNil(CareSensAirProtocol.parseRecord(Array(frame.prefix(83))))
        XCTAssertEqual(CareSensAirProtocol.parseRecord(frame + [0])?.sequence, reading?.sequence)
        frame[1] = 2
        XCTAssertNil(CareSensAirProtocol.parseRecord(frame))
        frame[1] = 1
        frame[0] = 0xC4
        XCTAssertNil(CareSensAirProtocol.parseRecord(frame))
    }

    func testRecordTimestampUsesTheLegacyBatchClockUnlessTheSensorClockIsReal() {
        let now: Int64 = 1_709_730_000
        // a real sensor clock is kept as it is
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: now + 7200, now: now, batchCount: 3, batchIndex: 1), now + 7200)
        // below the sentinel the clock is not real: five minutes per record still to come in the batch
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: 0, now: now, batchCount: 3, batchIndex: 1), now - 600)
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: 0, now: now, batchCount: 3, batchIndex: 3), now)
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: 31_532_399, now: now, batchCount: 1, batchIndex: 1), now)
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: 31_532_400, now: now, batchCount: 3, batchIndex: 1), 31_532_400)
        // the batch arithmetic is unsigned 32 bit
        XCTAssertEqual(CareSensAirRecordClock.timestamp(sensorSeconds: 0, now: 100, batchCount: 5, batchIndex: 1), (100 - 1200) & 0xFFFF_FFFF)
    }
}

final class CareSensAirInfoAssemblerTests: XCTestCase {

    private typealias Support = CareSensAirTestSupport
    private let end = CareSensAirTestSupport.bytes("c203")

    /// Header packed independently with Python struct, 652 patterned continuation bytes, checksum from binascii.crc_hqx.
    private func fixture() -> [UInt8] {
        let header = Support.bytes(
            "810000a0bf00006040000088400000403f000048410000903f4c4f5431323334000000" +
            "53594e544845544943313233323931323331201c2c015802fa1201a50000fa430000204203")
        let continuation = (0..<652).map { UInt8(truncatingIfNeeded: $0 * 47 + 31) }
        return header + continuation + Support.bytes("9db7")
    }

    private func receive(_ payload: [UInt8], _ sizes: [Int]) -> CareSensAirInfoAssembler {
        let assembler = CareSensAirInfoAssembler()
        guard case .pending = assembler.accept(Support.bytes("c201") + Array(payload.prefix(72))) else {
            XCTFail("the header frame must be pending")
            return assembler
        }
        var offset = 72
        for size in sizes {
            guard case .pending = assembler.accept(Support.bytes("c202") + Array(payload[offset..<offset + size])) else {
                XCTFail("a continuation frame must be pending")
                return assembler
            }
            offset += size
        }
        return assembler
    }

    private func failure(_ result: CareSensAirInfoAssembler.Result) -> CareSensAirInfoAssembler.Failure? {
        if case .rejected(let failure) = result { return failure }
        return nil
    }

    func testChecksumValidTransferDecodesEveryPackedHeaderField() {
        let payload = fixture()
        let assembler = receive(payload, [157, 205, 292])
        // the terminator contributes no bytes to the checksum
        guard case .verified(let verified) = assembler.accept(Support.bytes("c203abcd")) else { return XCTFail("expected a verified transfer") }
        let header = verified.header
        XCTAssertEqual(header.sensorVersion, 129)
        XCTAssertEqual(header.ycept, -1.25)
        XCTAssertEqual(header.slope100, 3.5)
        XCTAssertEqual(header.slope, 4.25)
        XCTAssertEqual(header.r2, 0.75)
        XCTAssertEqual(header.t90, 12.5)
        XCTAssertEqual(header.slopeRatio, 1.125)
        XCTAssertEqual(header.lot, "LOT1234")
        XCTAssertEqual(header.sensorId, "SYNTHETIC123")
        XCTAssertEqual(header.expiry, "291231")
        XCTAssertEqual(header.stabilizationInterval, 7200)
        XCTAssertEqual(header.cgmDataInterval, 300)
        XCTAssertEqual(header.bleAdvInterval, 600)
        XCTAssertEqual(header.bleAdvDuration, 250)
        XCTAssertEqual(header.age, 18)
        XCTAssertEqual(header.allowedList, 0xA501)
        XCTAssertEqual(header.maxGlucose, 500)
        XCTAssertEqual(header.minGlucose, 40)
        XCTAssertEqual(header.libraryVersion, 3)
        XCTAssertEqual(verified.payloadWithChecksum, payload)
        XCTAssertEqual(verified.continuationDataSizes, [157, 205, 290])
        XCTAssertEqual(verified.wireChunkSizes, [72, 157, 205, 292])
        XCTAssertEqual(failure(assembler.accept(end)), .closed)
    }

    func testAcceptsDifferentContinuationBoundariesWithoutInterpretingThem() {
        var payload = fixture()
        payload[71] = 1
        payload[724] = 0xD6
        payload[725] = 0x15
        // deliberately split the checksum word across two continuation frames
        let assembler = receive(payload, [202, 125, 326, 1])
        guard case .verified(let verified) = assembler.accept(end) else { return XCTFail("expected a verified transfer") }
        XCTAssertEqual(verified.header.libraryVersion, 1)
        XCTAssertEqual(verified.payloadWithChecksum, payload)
    }

    func testRejectsBadChecksumEvenWhenAllBytesArePresent() {
        var payload = fixture()
        payload[389] ^= 1
        XCTAssertEqual(failure(receive(payload, [327, 327]).accept(end)), .checksum)

        var swapped = fixture()
        swapped[724] = 0xB7
        swapped[725] = 0x9D
        XCTAssertEqual(failure(receive(swapped, [327, 327]).accept(end)), .checksum)
    }

    func testShortTransferCanSupplyChecksumInlineOrInTerminator() {
        let payload = Array(fixture().prefix(434)) + Support.bytes("6cba")
        guard case .verified(let inline) = receive(payload, [157, 207]).accept(end),
              case .verified(let terminal) = receive(payload, [157, 205]).accept(Support.bytes("c2036cba")) else {
            return XCTFail("both transfers must verify")
        }
        XCTAssertEqual(inline.wireChunkSizes, [72, 157, 207])
        XCTAssertEqual(terminal.wireChunkSizes, [72, 157, 205])
        for result in [inline, terminal] {
            XCTAssertEqual(result.payloadWithChecksum, payload)
            XCTAssertEqual(result.continuationDataSizes, [157, 205])
        }
    }

    func testIgnoresChecksumCoveredBytesBeyondThePackedHeader() {
        let unpadded = fixture()
        let assembler = CareSensAirInfoAssembler()
        guard case .pending = assembler.accept(Support.bytes("c201") + Array(unpadded.prefix(72)) + [0x99]),
              case .pending = assembler.accept(Support.bytes("c202") + Array(unpadded[72..<229])),
              case .pending = assembler.accept(Support.bytes("c202") + Array(unpadded[229..<434])) else {
            return XCTFail("every frame must be pending")
        }
        guard case .verified(let transfer) = assembler.accept(Support.bytes("c203e17c")) else { return XCTFail("expected a verified transfer") }
        XCTAssertEqual(transfer.headerPayloadSize, 73)
        XCTAssertEqual(transfer.wireChunkSizes, [73, 157, 205])
    }

    func testRetainsNonFiniteMetadataForTheFactoryBuilder() {
        var payload = fixture()
        payload.replaceSubrange(1..<5, with: Support.bytes("0000c07f"))
        payload[724] = 0xD8
        payload[725] = 0x91
        guard case .verified(let verified) = receive(payload, [327, 327]).accept(end) else { return XCTFail("expected a verified transfer") }
        XCTAssertTrue(verified.header.ycept.isNaN)
    }

    func testFailsClosedOnMalformedOrOutOfOrderFrames() {
        let header = Support.bytes("c201") + Array(fixture().prefix(72))
        XCTAssertEqual(failure(CareSensAirInfoAssembler().accept(Support.bytes("c2"))), .unexpectedFrame)
        XCTAssertEqual(failure(CareSensAirInfoAssembler().accept(Support.bytes("c202ab"))), .outOfOrder)
        XCTAssertEqual(failure(CareSensAirInfoAssembler().accept(end)), .incomplete)
        XCTAssertEqual(failure(CareSensAirInfoAssembler().accept(Array(header.prefix(73)))), .frameSize)

        let bad: [([UInt8], CareSensAirInfoAssembler.Failure)] = [
            (header, .outOfOrder),
            (Support.bytes("c202"), .frameSize),
            (Support.bytes("c202") + [UInt8](repeating: 0, count: 655), .frameSize),
            (Support.bytes("c204"), .unexpectedFrame),
            (end, .incomplete),
        ]
        for (frame, expected) in bad {
            let assembler = CareSensAirInfoAssembler()
            guard case .pending = assembler.accept(header) else { return XCTFail("the header must be pending") }
            XCTAssertEqual(failure(assembler.accept(frame)), expected)
            XCTAssertEqual(failure(assembler.accept(header)), .closed)
        }
        XCTAssertEqual(failure(receive(fixture(), [327, 326]).accept(end)), .checksum)
    }
}
