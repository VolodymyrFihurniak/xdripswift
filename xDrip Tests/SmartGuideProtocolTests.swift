//
//  SmartGuideProtocolTests.swift
//  xdripTests
//
//  Expected values come from `tools/smartguide_reference.py`, an independent Python port of xDrip+ `libglupro`
//  (`CRC`, `Packet`, `Status`) and the Nordic Android-BLE-Library 2.6.1 CGM parsers; its CRC is checked against the
//  catalogued check value of CRC-16/MCRF4XX ("123456789" -> 0x6F91) and the SFLOAT values are the decimal
//  arithmetic of the IEEE 11073 16 bit format. Nothing here was compared with a real sensor.
//

import XCTest
@testable import xdrip

enum SmartGuideTestSupport {

    /// "0F E3 5F" or "0fe35f" to bytes.
    static func bytes(_ hex: String) -> [UInt8] {
        let digits = Array(hex.filter { $0 != " " })
        var result = [UInt8]()
        var index = 0
        while index + 1 < digits.count {
            result.append(UInt8(String(digits[index...index + 1]), radix: 16) ?? 0)
            index += 2
        }
        return result
    }

    static func hex(_ bytes: [UInt8]) -> String {
        return bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

final class SmartGuideChecksumTests: XCTestCase {

    func testCrcMatchesTheCataloguedCheckValue() {
        XCTAssertEqual(SmartGuideCRC.crc16(Array("123456789".utf8)), 0x6F91)
    }

    func testCrcOfASingleByteAndTheAppendedForm() {
        XCTAssertEqual(SmartGuideCRC.crc16([0x02]), 0x2C95)
        XCTAssertEqual(SmartGuideCRC.appended([0x02]), [0x02, 0x95, 0x2C])
    }

    func testCrcValidityNeedsTheTwoBytesAfterTheData() {
        XCTAssertTrue(SmartGuideCRC.isValid([0x02, 0x95, 0x2C], dataLength: 1))
        XCTAssertFalse(SmartGuideCRC.isValid([0x02, 0x95, 0x2D], dataLength: 1))
        XCTAssertFalse(SmartGuideCRC.isValid([0x02, 0x95], dataLength: 1))
        XCTAssertFalse(SmartGuideCRC.isValid([0x02, 0x95, 0x2C], dataLength: -1))
    }
}

final class SmartGuideSFloatTests: XCTestCase {

    func testReservedPatterns() {
        XCTAssertEqual(SmartGuideSFloat.decode(0xFE, 0x07), Float.infinity)
        XCTAssertTrue(SmartGuideSFloat.decode(0xFF, 0x07).isNaN)
        XCTAssertTrue(SmartGuideSFloat.decode(0x00, 0x08).isNaN)
        XCTAssertTrue(SmartGuideSFloat.decode(0x01, 0x08).isNaN)
        XCTAssertEqual(SmartGuideSFloat.decode(0x02, 0x08), -Float.infinity)
    }

    func testMantissaAndExponent() {
        // 0xFF1 = -15 as a 12 bit number, exponent 0xF = -1
        XCTAssertEqual(SmartGuideSFloat.decode(0xF1, 0xFF), -1.5)
        // 0x463 = 1123, exponent -1
        XCTAssertEqual(SmartGuideSFloat.decode(0x63, 0xF4), Float(112.3))
        XCTAssertEqual(SmartGuideSFloat.decode(0x78, 0x00), 120)
        XCTAssertEqual(SmartGuideSFloat.decode(0x00, 0x00), 0)
    }

    func testDecimalValueKeepsTheShortTextOfTheFloat() {
        XCTAssertEqual(SmartGuideSFloat.decimalValue(Float(112.3)), 112.3)
        XCTAssertEqual(SmartGuideSFloat.decimalValue(120), 120)
    }

    func testIntegerEncoding() {
        XCTAssertEqual(SmartGuideSFloat.encodeInteger(120), [0x78, 0x00])
        XCTAssertEqual(SmartGuideSFloat.encodeInteger(400), [0x90, 0x01])
        XCTAssertEqual(SmartGuideSFloat.encodeInteger(2045), [0xFD, 0x07])
        XCTAssertNil(SmartGuideSFloat.encodeInteger(2046))
        XCTAssertNil(SmartGuideSFloat.encodeInteger(-1))
    }
}

final class SmartGuideMeasurementTests: XCTestCase {

    private func bytes(_ hex: String) -> [UInt8] { return SmartGuideTestSupport.bytes(hex) }

    func testPlainRecord() {
        let batch = SmartGuideMeasurementParser.parse(bytes("06 00 78 00 E8 03"))
        XCTAssertNil(batch.problem)
        XCTAssertEqual(batch.records.count, 1)
        let record = batch.records[0]
        XCTAssertEqual(record.glucose, 120)
        XCTAssertEqual(record.timeOffsetMinutes, 1000)
        XCTAssertNil(record.trend)
        XCTAssertNil(record.quality)
        XCTAssertNil(record.annunciation)
        XCTAssertFalse(record.secured)
    }

    func testRecordWithAllOptionalFieldsAndACrc() {
        let batch = SmartGuideMeasurementParser.parse(bytes("0F E3 5F 00 ED 03 02 04 40 FE F0 64 00 1F 13"))
        XCTAssertNil(batch.problem)
        XCTAssertEqual(batch.records.count, 1)
        let record = batch.records[0]
        XCTAssertEqual(record.glucose, 95)
        XCTAssertEqual(record.timeOffsetMinutes, 1005)
        XCTAssertEqual(record.trend.map { SmartGuideSFloat.decimalValue($0) }, 25.4)
        XCTAssertEqual(record.quality, 100)
        XCTAssertTrue(record.secured)
        XCTAssertEqual(record.annunciation, SmartGuideAnnunciation(warning: 0x02, calibrationTemperature: 0x04, status: 0x40))
        XCTAssertEqual(record.annunciation?.deviceBatteryLow, true)
        XCTAssertEqual(record.annunciation?.calibrationRecommended, true)
        XCTAssertEqual(record.annunciation?.resultLowerThanDeviceCanProcess, true)
        XCTAssertEqual(record.annunciation?.sensorMalfunction, false)
    }

    func testTwoRecordsInOneNotification() {
        let batch = SmartGuideMeasurementParser.parse(bytes("06 00 64 00 DE 03 09 80 68 00 E3 03 01 A3 11"))
        XCTAssertNil(batch.problem)
        XCTAssertEqual(batch.records.map { $0.glucose }, [100, 104])
        XCTAssertEqual(batch.records.map { $0.timeOffsetMinutes }, [990, 995])
        XCTAssertEqual(batch.records.map { $0.secured }, [false, true])
        XCTAssertNil(batch.records[0].annunciation)
        XCTAssertEqual(batch.records[1].annunciation, SmartGuideAnnunciation(warning: 0, calibrationTemperature: 0, status: 0x01))
        XCTAssertEqual(batch.records[1].annunciation?.resultLowerThanPatientLow, true)
    }

    func testAWrongCrcDropsTheRecordAndSaysSo() {
        var raw = bytes("0F E3 5F 00 ED 03 02 04 40 FE F0 64 00 1F 13")
        raw[raw.count - 1] ^= 0xFF
        let batch = SmartGuideMeasurementParser.parse(raw)
        XCTAssertEqual(batch.problem, .crc)
        XCTAssertTrue(batch.records.isEmpty)
    }

    func testTruncatedPacketsAreInvalid() {
        let plain = SmartGuideMeasurementParser.parse(bytes("06 00 78 00 E8"))
        XCTAssertEqual(plain.problem, .invalid)
        XCTAssertTrue(plain.records.isEmpty)

        XCTAssertEqual(SmartGuideMeasurementParser.parse([]).problem, .invalid)
        // a size byte below the minimum
        XCTAssertEqual(SmartGuideMeasurementParser.parse(bytes("05 00 78 00 E8 03")).problem, .invalid)
        // flags that promise more fields than the size says
        XCTAssertEqual(SmartGuideMeasurementParser.parse(bytes("06 01 78 00 E8 03")).problem, .invalid)
    }

    func testRecordsBeforeABrokenOneAreKept() {
        let cut = SmartGuideMeasurementParser.parse(bytes("06 00 64 00 DE 03 09 80 68 00 E3 03 01 A3"))
        XCTAssertEqual(cut.problem, .invalid)
        XCTAssertEqual(cut.records.map { $0.glucose }, [100])

        let leftover = SmartGuideMeasurementParser.parse(bytes("06 00 64 00 DE 03 09"))
        XCTAssertEqual(leftover.problem, .invalid)
        XCTAssertEqual(leftover.records.count, 1)
    }

    func testLowHighAndNotANumber() {
        XCTAssertEqual(SmartGuideMeasurementParser.parse(bytes("06 00 02 08 0C 00")).records.first?.glucose, -Float.infinity)
        XCTAssertEqual(SmartGuideMeasurementParser.parse(bytes("06 00 FE 07 0C 00")).records.first?.glucose, Float.infinity)
        XCTAssertEqual(SmartGuideMeasurementParser.parse(bytes("06 00 FF 07 0C 00")).records.first?.glucose.isNaN, true)
    }

    func testStatusBitsFollowNordicsMapping() {
        let warning = SmartGuideAnnunciation(warning: 0x3F, calibrationTemperature: 0, status: 0)
        XCTAssertTrue(warning.sessionStopped && warning.deviceBatteryLow && warning.sensorTypeIncorrect
            && warning.sensorMalfunction && warning.deviceSpecificAlert && warning.generalDeviceFault)
        XCTAssertTrue(warning.withholdsGlucose)

        let calibration = SmartGuideAnnunciation(warning: 0, calibrationTemperature: 0x3F, status: 0)
        XCTAssertTrue(calibration.timeSynchronizationRequired && calibration.calibrationNotAllowed && calibration.calibrationRecommended
            && calibration.calibrationRequired && calibration.temperatureTooHigh && calibration.temperatureTooLow)
        XCTAssertFalse(calibration.withholdsGlucose)

        let status = SmartGuideAnnunciation(warning: 0, calibrationTemperature: 0, status: 0xFF)
        XCTAssertTrue(status.resultLowerThanPatientLow && status.resultHigherThanPatientHigh && status.resultLowerThanHypo
            && status.resultHigherThanHyper && status.rateOfDecreaseExceeded && status.rateOfIncreaseExceeded
            && status.resultLowerThanDeviceCanProcess && status.resultHigherThanDeviceCanProcess)

        XCTAssertTrue(SmartGuideAnnunciation().isClear)
        XCTAssertFalse(status.isClear)
    }
}

final class SmartGuideStatusAndSessionTests: XCTestCase {

    private func bytes(_ hex: String) -> [UInt8] { return SmartGuideTestSupport.bytes(hex) }

    func testStatusWithoutAndWithCrc() {
        let plain = SmartGuideStatusParser.parse(bytes("E8 03 00 02 00"))
        XCTAssertEqual(plain?.timeOffsetMinutes, 1000)
        XCTAssertEqual(plain?.annunciation.calibrationNotAllowed, true)
        XCTAssertEqual(plain?.secured, false)

        let secured = SmartGuideStatusParser.parse(bytes("2C 01 00 00 08 DA B7"))
        XCTAssertEqual(secured?.timeOffsetMinutes, 300)
        XCTAssertEqual(secured?.annunciation.resultHigherThanHyper, true)
        XCTAssertEqual(secured?.secured, true)

        XCTAssertNil(SmartGuideStatusParser.parse(bytes("2C 01 00 00 08 DA B8")))
        XCTAssertNil(SmartGuideStatusParser.parse(bytes("01 02 03 04 05 06")))
        XCTAssertNil(SmartGuideStatusParser.parse(bytes("01 02 03 04")))
    }

    func testRunTime() {
        XCTAssertEqual(SmartGuideSessionRunTime.parse(bytes("50 01 C6 32")), 336)
        XCTAssertEqual(SmartGuideSessionRunTime.parse(bytes("50 01")), 336)
        XCTAssertNil(SmartGuideSessionRunTime.parse(bytes("50 01 C6 33")))
        XCTAssertNil(SmartGuideSessionRunTime.parse(bytes("50")))
    }

    func testEffectiveRunTimeFallsBackTo336Hours() {
        XCTAssertEqual(SmartGuideSessionRunTime.effectiveHours(nil), 336)
        XCTAssertEqual(SmartGuideSessionRunTime.effectiveHours(0), 336)
        XCTAssertEqual(SmartGuideSessionRunTime.effectiveHours(720), 336)
        XCTAssertEqual(SmartGuideSessionRunTime.effectiveHours(719), 719)
        XCTAssertEqual(SmartGuideSessionRunTime.effectiveHours(240), 240)
    }

    func testSessionStartParsesInUtcAndWithZones() {
        XCTAssertEqual(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 08 00 00 00 00 3A 0C")), 1_796_112_000)
        // 10:00 local at UTC+2 (8 units of 15 minutes), no daylight saving
        XCTAssertEqual(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 0A 00 00 08 00")), 1_796_112_000)
        // 06:00 local at UTC-2 (0xF8 = -8 units)
        XCTAssertEqual(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 06 00 00 F8 00")), 1_796_112_000)
        // 09:00 local, UTC, one hour of daylight saving (code 4)
        XCTAssertEqual(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 09 00 00 00 04")), 1_796_112_000)
    }

    func testSessionStartRefusesWhatNordicRefuses() {
        XCTAssertNil(SmartGuideSessionStart.parse(bytes("EA 07 0D 01 0A 00 00 00 00")))   // month 13
        XCTAssertNil(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 18 00 00 00 00")))   // hour 24
        XCTAssertNil(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 0A 00 00 00 03")))   // daylight saving code 3
        XCTAssertNil(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 08 00 00 00 00 3A 0D")))   // wrong CRC
        XCTAssertNil(SmartGuideSessionStart.parse(bytes("EA 07 0C 01 08 00 00 00")))   // too short
    }

    func testSessionStartBuildMatchesThePythonPort() {
        // 2026-12-08 11:02:19 UTC
        let packet = SmartGuideSessionStart.build(unixSeconds: 1_796_727_739)
        XCTAssertEqual(SmartGuideTestSupport.hex(packet), "EA 07 0C 08 0B 02 13 00 00 02 67")
        XCTAssertEqual(SmartGuideSessionStart.parse(packet), 1_796_727_739)
        XCTAssertEqual(SmartGuideTestSupport.hex(SmartGuideSessionStart.build(unixSeconds: 1_796_112_000)), "EA 07 0C 01 08 00 00 00 00 3A 0C")
    }

    func testCalendarArithmetic() {
        XCTAssertEqual(SmartGuideSessionStart.daysFromCivil(year: 1970, month: 1, day: 1), 0)
        XCTAssertEqual(SmartGuideSessionStart.daysFromCivil(year: 2000, month: 3, day: 1), 11_017)
        let date = SmartGuideSessionStart.civilFromDays(20_795)
        XCTAssertEqual(date.year, 2026)
        XCTAssertEqual(date.month, 12)
        XCTAssertEqual(date.day, 8)
    }
}

final class SmartGuideControlTests: XCTestCase {

    private func hex(_ bytes: [UInt8]?) -> String { return SmartGuideTestSupport.hex(bytes ?? []) }

    func testRecordAccessRequests() {
        XCTAssertEqual(hex(SmartGuideRACP.reportRange(fromMinutes: 100, toMinutes: 220)), "01 04 01 64 00 DC 00")
        XCTAssertEqual(hex(SmartGuideRACP.reportFrom(minutes: 300)), "01 03 01 2C 01")
        XCTAssertEqual(hex(SmartGuideRACP.reportLast), "01 06")
        // values are clamped into a UINT16
        XCTAssertEqual(hex(SmartGuideRACP.reportRange(fromMinutes: -5, toMinutes: 70_000)), "01 04 01 00 00 FF FF")
    }

    func testRecordAccessResponses() {
        XCTAssertEqual(SmartGuideRACP.parse([0x06, 0x00, 0x01, 0x01]), .result(requestOpCode: 1, code: 1))
        XCTAssertEqual(SmartGuideRACP.parse([0x06, 0x00, 0x01, 0x01])?.isSuccess, true)
        XCTAssertEqual(SmartGuideRACP.parse([0x06, 0x00, 0x01, 0x06]), .result(requestOpCode: 1, code: 6))
        XCTAssertEqual(SmartGuideRACP.parse([0x06, 0x00, 0x01, 0x06])?.isNoRecords, true)
        XCTAssertEqual(SmartGuideRACP.parse([0x05, 0x00, 0x2C, 0x01]), .count(300))
        XCTAssertEqual(SmartGuideRACP.parse([0x05, 0x00, 0x07]), .count(7))
        XCTAssertEqual(SmartGuideRACP.parse([0x05, 0x00, 0x01, 0x00, 0x00, 0x00]), .count(1))
        XCTAssertNil(SmartGuideRACP.parse([0x05, 0x00, 0x01, 0x02, 0x03]))
        XCTAssertNil(SmartGuideRACP.parse([0x06, 0x01, 0x01, 0x01]))
        XCTAssertNil(SmartGuideRACP.parse([0x07, 0x00, 0x01, 0x01]))
        XCTAssertNil(SmartGuideRACP.parse([0x06, 0x00]))
    }

    func testIntervalCommands() {
        XCTAssertEqual(hex(SmartGuideOps.getInterval()), "02 95 2C")
        XCTAssertEqual(hex(SmartGuideOps.setInterval(minutes: 5)), "01 05 CD BE")
        XCTAssertEqual(hex(SmartGuideOps.setInterval(minutes: 0)), "01 00 60 E9")
        XCTAssertEqual(hex(SmartGuideOps.setInterval(minutes: 255)), "01 FF 18 E6")
        XCTAssertNil(SmartGuideOps.setInterval(minutes: 256))
        XCTAssertNil(SmartGuideOps.setInterval(minutes: -1))
    }

    func testCalibrationCommand() {
        XCTAssertEqual(hex(SmartGuideOps.calibration(glucoseMgdl: 120, calibrationTimeMinutes: 10, nextCalibrationMinutes: 730)),
                       "04 78 00 0A 00 11 DA 02 00 00 00 6A 02")
        // the byte xDrip+ effectively sends, kept selectable
        XCTAssertEqual(hex(SmartGuideOps.calibration(glucoseMgdl: 120, calibrationTimeMinutes: 10, nextCalibrationMinutes: 730, typeAndLocation: 0x01)),
                       "04 78 00 0A 00 01 DA 02 00 00 00 DA 40")
        XCTAssertEqual(hex(SmartGuideOps.calibration(glucoseMgdl: 400, calibrationTimeMinutes: 65_535, nextCalibrationMinutes: 0)),
                       "04 90 01 FF FF 11 00 00 00 00 00 30 A9")
        XCTAssertEqual(hex(SmartGuideOps.calibration(glucoseMgdl: 40, calibrationTimeMinutes: 1, nextCalibrationMinutes: 721)),
                       "04 28 00 01 00 11 D1 02 00 00 00 C3 61")
        XCTAssertNil(SmartGuideOps.calibration(glucoseMgdl: 2046, calibrationTimeMinutes: 1, nextCalibrationMinutes: 1))
        XCTAssertNil(SmartGuideOps.calibration(glucoseMgdl: 100, calibrationTimeMinutes: 65_536, nextCalibrationMinutes: 1))
        XCTAssertNil(SmartGuideOps.calibration(glucoseMgdl: 100, calibrationTimeMinutes: 1, nextCalibrationMinutes: -1))
    }

    func testControlPointResponses() {
        XCTAssertEqual(SmartGuideOps.parse(SmartGuideCRC.appended([0x03, 0x05])), .interval(minutes: 5))
        XCTAssertEqual(SmartGuideOps.parse([0x03, 0x05]), .interval(minutes: 5))
        XCTAssertEqual(SmartGuideOps.parse(SmartGuideCRC.appended([0x1C, 0x04, 0x01])), .result(requestOpCode: 4, code: 1))
        XCTAssertEqual(SmartGuideOps.parse(SmartGuideCRC.appended([0x1C, 0x04, 0x01]))?.isSuccess, true)
        XCTAssertEqual(SmartGuideOps.parse(SmartGuideCRC.appended([0x1C, 0x04, 0x05])), .result(requestOpCode: 4, code: 5))
        XCTAssertEqual(SmartGuideOps.parse(SmartGuideCRC.appended([0x1C, 0x04, 0x05]))?.isSuccess, false)
        XCTAssertEqual(SmartGuideOps.parse([0x06] + [UInt8](repeating: 0, count: 10)), .other(opCode: 6))
        // a CRC that does not match, a short packet and an opcode the parser does not know
        XCTAssertNil(SmartGuideOps.parse([0x03, 0x05, 0x00, 0x00]))
        XCTAssertNil(SmartGuideOps.parse([0x03]))
        XCTAssertNil(SmartGuideOps.parse([0x01, 0x05]))
    }
}
