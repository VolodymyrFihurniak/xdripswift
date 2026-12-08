//
//  SmartGuideProtocol.swift
//  xdrip
//
//  Wire formats of the Accu-Chek SmartGuide CGM, ported from xDrip+ (`libglupro`: `CRC`, `Packet`, `Status`, `GluProBle`;
//  GPL-3.0, see THIRD_PARTY_NOTICES.md). The SmartGuide speaks the standard Bluetooth Continuous Glucose Monitoring
//  profile, so xDrip+ reads most of it with the Nordic Android-BLE-Library 2.6.1 parsers
//  (`ContinuousGlucoseMeasurementDataCallback`, `CGMStatusDataCallback`, `CGMSessionStartTimeDataCallback`,
//  `CGMSessionRunTimeDataCallback`, `CGMSpecificOpsControlPointData`, the record access control point callbacks);
//  this file reproduces what those parsers accept, including their quirks, as pure functions: no Bluetooth, no storage,
//  so every line can be checked against `tools/smartguide_reference.py` (an independent Python port that makes the
//  expected values of `SmartGuideProtocolTests`).
//
//  Deviations from xDrip+, all deliberate and documented in `docs/smartguide.md`:
//  - the session start time is decoded with its zone in 15-minute units (xDrip+ reads the raw unit as minutes, which
//    gives the same answer only for UTC);
//  - the calibration "type and sample location" byte is the spec's (finger, capillary whole blood: 0x11); the Nordic
//    builder xDrip+ uses shifts the location by eight bits and writes a UINT8, so it effectively sends 0x01.
//
//  Never compiled here and never tried on a real sensor.
//

import Foundation

// MARK: - constants

enum SmartGuideGATT {
    /// The Continuous Glucose Monitoring service. xDrip+ scans for this service and takes every device that advertises it.
    static let service = "181F"
    static let measurement = "2AA7"
    static let status = "2AA9"
    static let sessionStartTime = "2AAA"
    static let sessionRunTime = "2AAB"
    static let opsControlPoint = "2AAC"
    static let recordAccessControlPoint = "2A52"

    static let deviceInformationService = "180A"
    static let firmwareRevision = "2A26"
    static let manufacturerName = "2A29"
    static let modelNumber = "2A24"
    static let serialNumber = "2A25"
    static let hardwareRevision = "2A27"
}

enum SmartGuideConstants {
    static let displayName = "Accu-Chek SmartGuide"
    /// xDrip+ `GluProBackFill`: never ask for more than eight hours back.
    static let maximumBackfillMinutes = 480
    /// The Session Run Time characteristic holds hours; a value of 0 or a month or more means "not usable".
    static let defaultSessionHours = 336
    static let maximumSessionHours = 720
    /// The sensor's own reporting period until the sensor says otherwise (xDrip+ `GluProService`: "5").
    static let defaultPeriodMinutes = 5
    /// xDrip+ `GluProService`: a reading that says LOW is stored as 38 mg/dL.
    static let lowReadingMgdl = 38.0
    /// xDrip+ `bgReadingInsertFromGluPro`: nothing above 600 mg/dL is stored.
    static let highestStoredMgdl = 600.0
}

// MARK: - CRC-16/MCRF4XX

/// The end-to-end CRC of the CGM profile (polynomial 0x1021 reflected = 0x8408, initial value 0xFFFF, no final xor),
/// appended little endian. xDrip+ `CRC.java`.
enum SmartGuideCRC {

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0x8408
                } else {
                    crc = crc >> 1
                }
            }
        }
        return crc
    }

    static func appended(_ bytes: [UInt8]) -> [UInt8] {
        let crc = crc16(bytes)
        var result = bytes
        result.append(UInt8(crc & 0xFF))
        result.append(UInt8(crc >> 8))
        return result
    }

    /// True when the two bytes at `dataLength` are the CRC of the first `dataLength` bytes.
    static func isValid(_ bytes: [UInt8], dataLength: Int) -> Bool {
        guard dataLength >= 0, bytes.count >= dataLength + 2 else { return false }
        let stored = UInt16(bytes[dataLength]) | (UInt16(bytes[dataLength + 1]) << 8)
        return stored == crc16(Array(bytes[0..<dataLength]))
    }
}

// MARK: - SFLOAT

/// IEEE 11073 16 bit float as Nordic's `Data.getFloatValue(FORMAT_SFLOAT)` reads it: a 12 bit signed mantissa and a 4 bit
/// signed exponent of ten, with the reserved patterns for +infinity, NaN and -infinity.
enum SmartGuideSFloat {

    static func decode(_ low: UInt8, _ high: UInt8) -> Float {
        if high == 0x07 && low == 0xFE { return Float.infinity }
        if (high == 0x07 && low == 0xFF) || (high == 0x08 && low == 0x00) || (high == 0x08 && low == 0x01) { return Float.nan }
        if high == 0x08 && low == 0x02 { return -Float.infinity }
        var mantissa = Int(low) + (Int(high & 0x0F) << 8)
        if mantissa >= 0x0800 { mantissa -= 0x1000 }
        var exponent = Int(high >> 4)
        if exponent >= 0x08 { exponent -= 0x10 }
        // Nordic multiplies in double precision and narrows to float
        return Float(Double(mantissa) * pow(10.0, Double(exponent)))
    }

    /// Only whole numbers are ever written (a calibration value in mg/dL): mantissa 0...2045, exponent 0.
    static func encodeInteger(_ value: Int) -> [UInt8]? {
        guard value >= 0, value <= 0x07FD else { return nil }
        return [UInt8(value & 0xFF), UInt8((value >> 8) & 0x0F)]
    }

    /// xDrip+ stores the float through its decimal text (`Double.parseDouble(Float.toString(f))`), so 112.3f becomes
    /// 112.3 and not 112.30000305175781.
    static func decimalValue(_ value: Float) -> Double {
        return Double(String(describing: value)) ?? Double(value)
    }
}

// MARK: - sensor status annunciation

/// The three annunciation octets of the CGM profile. Nordic calls them `warningStatus`, `calibrationTempStatus` and
/// `sensorStatus`; the bit meanings below are Nordic's `CGMStatus` / `ContinuousGlucoseMeasurementResponse` mapping
/// and were not checked against the Bluetooth specification text.
struct SmartGuideAnnunciation: Equatable {
    var warning: UInt8 = 0
    var calibrationTemperature: UInt8 = 0
    var status: UInt8 = 0

    var sessionStopped: Bool { return warning & 0x01 != 0 }
    var deviceBatteryLow: Bool { return warning & 0x02 != 0 }
    var sensorTypeIncorrect: Bool { return warning & 0x04 != 0 }
    var sensorMalfunction: Bool { return warning & 0x08 != 0 }
    var deviceSpecificAlert: Bool { return warning & 0x10 != 0 }
    var generalDeviceFault: Bool { return warning & 0x20 != 0 }

    var timeSynchronizationRequired: Bool { return calibrationTemperature & 0x01 != 0 }
    var calibrationNotAllowed: Bool { return calibrationTemperature & 0x02 != 0 }
    var calibrationRecommended: Bool { return calibrationTemperature & 0x04 != 0 }
    var calibrationRequired: Bool { return calibrationTemperature & 0x08 != 0 }
    var temperatureTooHigh: Bool { return calibrationTemperature & 0x10 != 0 }
    var temperatureTooLow: Bool { return calibrationTemperature & 0x20 != 0 }

    var resultLowerThanPatientLow: Bool { return status & 0x01 != 0 }
    var resultHigherThanPatientHigh: Bool { return status & 0x02 != 0 }
    var resultLowerThanHypo: Bool { return status & 0x04 != 0 }
    var resultHigherThanHyper: Bool { return status & 0x08 != 0 }
    var rateOfDecreaseExceeded: Bool { return status & 0x10 != 0 }
    var rateOfIncreaseExceeded: Bool { return status & 0x20 != 0 }
    var resultLowerThanDeviceCanProcess: Bool { return status & 0x40 != 0 }
    var resultHigherThanDeviceCanProcess: Bool { return status & 0x80 != 0 }

    /// A value the sensor itself says it cannot stand behind. xDrip+ stores such readings anyway; the fork withholds them.
    var withholdsGlucose: Bool { return sensorMalfunction || generalDeviceFault }

    var isClear: Bool { return warning == 0 && calibrationTemperature == 0 && status == 0 }
}

// MARK: - parse problems

enum SmartGuideParseProblem: String, Equatable {
    /// The packet is too short, a record's size does not match its flags, or an unknown size.
    case invalid
    /// The end-to-end CRC of a record does not match.
    case crc
}

// MARK: - CGM measurement (2AA7)

struct SmartGuideMeasurement: Equatable {
    /// mg/dL as the sensor reports it: a number, +infinity, -infinity (LOW) or NaN.
    let glucose: Float
    /// Minutes since the session start.
    let timeOffsetMinutes: Int
    /// mg/dL per minute, when the record carries it.
    let trend: Float?
    /// Percent, when the record carries it.
    let quality: Float?
    let annunciation: SmartGuideAnnunciation?
    /// The record ended with a valid end-to-end CRC.
    let secured: Bool
}

struct SmartGuideMeasurementBatch {
    /// The records parsed before a problem (the Nordic parser keeps them).
    var records: [SmartGuideMeasurement]
    var problem: SmartGuideParseProblem?
}

/// One notification can hold several records, each starting with its own size byte (Nordic 2.6.1
/// `ContinuousGlucoseMeasurementDataCallback`): size, flags, glucose SFLOAT, time offset UINT16, then (by flag bits 5, 6, 7) the
/// warning, calibration/temperature and status octets, then (bits 0 and 1) trend and quality SFLOATs, then an optional CRC.
enum SmartGuideMeasurementParser {

    static func parse(_ raw: [UInt8]) -> SmartGuideMeasurementBatch {
        var records = [SmartGuideMeasurement]()
        guard !raw.isEmpty else { return SmartGuideMeasurementBatch(records: records, problem: .invalid) }
        var offset = 0
        while offset < raw.count {
            let size = Int(raw[offset])
            guard size >= 6, offset + size <= raw.count else {
                return SmartGuideMeasurementBatch(records: records, problem: .invalid)
            }
            let flags = raw[offset + 1]
            let trendPresent = flags & 0x01 != 0
            let qualityPresent = flags & 0x02 != 0
            let warningPresent = flags & 0x20 != 0
            let calibrationTemperaturePresent = flags & 0x40 != 0
            let statusPresent = flags & 0x80 != 0

            var dataSize = 6
            if trendPresent { dataSize += 2 }
            if qualityPresent { dataSize += 2 }
            if warningPresent { dataSize += 1 }
            if calibrationTemperaturePresent { dataSize += 1 }
            if statusPresent { dataSize += 1 }

            guard size == dataSize || size == dataSize + 2 else {
                return SmartGuideMeasurementBatch(records: records, problem: .invalid)
            }
            let secured = size == dataSize + 2
            if secured {
                let slice = Array(raw[offset..<offset + size])
                guard SmartGuideCRC.isValid(slice, dataLength: dataSize) else {
                    return SmartGuideMeasurementBatch(records: records, problem: .crc)
                }
            }

            var position = offset + 2
            let glucose = SmartGuideSFloat.decode(raw[position], raw[position + 1])
            position += 2
            let timeOffset = Int(raw[position]) | (Int(raw[position + 1]) << 8)
            position += 2

            var annunciation: SmartGuideAnnunciation?
            if warningPresent || calibrationTemperaturePresent || statusPresent {
                var octets = SmartGuideAnnunciation()
                if warningPresent {
                    octets.warning = raw[position]
                    position += 1
                }
                if calibrationTemperaturePresent {
                    octets.calibrationTemperature = raw[position]
                    position += 1
                }
                if statusPresent {
                    octets.status = raw[position]
                    position += 1
                }
                annunciation = octets
            }
            var trend: Float?
            if trendPresent {
                trend = SmartGuideSFloat.decode(raw[position], raw[position + 1])
                position += 2
            }
            var quality: Float?
            if qualityPresent {
                quality = SmartGuideSFloat.decode(raw[position], raw[position + 1])
                position += 2
            }
            records.append(SmartGuideMeasurement(glucose: glucose, timeOffsetMinutes: timeOffset, trend: trend, quality: quality,
                                                 annunciation: annunciation, secured: secured))
            offset += size
        }
        return SmartGuideMeasurementBatch(records: records, problem: nil)
    }
}

// MARK: - CGM status (2AA9), session start time (2AAA), session run time (2AAB)

struct SmartGuideStatusRead: Equatable {
    /// Minutes the sensor has been running (the "time offset" of the status).
    let timeOffsetMinutes: Int
    let annunciation: SmartGuideAnnunciation
    let secured: Bool
}

enum SmartGuideStatusParser {

    /// Time offset UINT16, three octets, optional CRC: 5 or 7 bytes.
    static func parse(_ raw: [UInt8]) -> SmartGuideStatusRead? {
        guard raw.count == 5 || raw.count == 7 else { return nil }
        if raw.count == 7, !SmartGuideCRC.isValid(raw, dataLength: 5) { return nil }
        let offset = Int(raw[0]) | (Int(raw[1]) << 8)
        let octets = SmartGuideAnnunciation(warning: raw[2], calibrationTemperature: raw[3], status: raw[4])
        return SmartGuideStatusRead(timeOffsetMinutes: offset, annunciation: octets, secured: raw.count == 7)
    }
}

enum SmartGuideSessionStart {

    /// Year UINT16, month, day, hour, minute, second, time zone SINT8 (15 minute units), DST offset code (0, 2, 4, 8 or 255), optional
    /// CRC: 9 or 11 bytes. Returns unix seconds, or nil for anything the Nordic parser refuses.
    static func parse(_ raw: [UInt8]) -> Int64? {
        guard raw.count == 9 || raw.count == 11 else { return nil }
        if raw.count == 11, !SmartGuideCRC.isValid(raw, dataLength: 9) { return nil }
        let year = Int(raw[0]) | (Int(raw[1]) << 8)
        let month = Int(raw[2])
        let day = Int(raw[3])
        let hour = Int(raw[4])
        let minute = Int(raw[5])
        let second = Int(raw[6])
        let zone = Int(Int8(bitPattern: raw[7]))
        let dst = Int(raw[8])
        guard year > 0, month >= 1, month <= 12, day >= 1, day <= 31, hour <= 23, minute <= 59, second <= 59 else { return nil }
        guard dst == 0 || dst == 2 || dst == 4 || dst == 8 || dst == 255 else { return nil }
        guard zone >= -48, zone <= 56 else { return nil }
        let dstMinutes = dst == 255 ? 0 : dst * 15
        let local = daysFromCivil(year: year, month: month, day: day) * 86_400 + Int64(hour * 3600 + minute * 60 + second)
        return local - Int64((zone * 15 + dstMinutes) * 60)
    }

    /// What xDrip+ writes (`Packet.setCgmSessionStartTime`): the given instant in UTC (zone 0, no DST) with the CRC, 11 bytes.
    static func build(unixSeconds: Int64) -> [UInt8] {
        let seconds = max(unixSeconds, 0)
        let days = seconds / 86_400
        let rest = Int(seconds % 86_400)
        let date = civilFromDays(days)
        var packet = [UInt8]()
        packet.append(UInt8(date.year & 0xFF))
        packet.append(UInt8((date.year >> 8) & 0xFF))
        packet.append(UInt8(date.month))
        packet.append(UInt8(date.day))
        packet.append(UInt8(rest / 3600))
        packet.append(UInt8((rest % 3600) / 60))
        packet.append(UInt8(rest % 60))
        packet.append(0)
        packet.append(0)
        return SmartGuideCRC.appended(packet)
    }

    // Howard Hinnant's civil calendar algorithms, valid for the years that matter here (no time zone database involved).
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int64 {
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = Int64(month > 2 ? month - 3 : month + 9)
        let doy = (153 * mp + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civilFromDays(_ days: Int64) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (year: Int(m <= 2 ? y + 1 : y), month: Int(m), day: Int(d))
    }
}

enum SmartGuideSessionRunTime {

    /// UINT16 hours, optional CRC: 2 or 4 bytes.
    static func parse(_ raw: [UInt8]) -> Int? {
        guard raw.count == 2 || raw.count == 4 else { return nil }
        if raw.count == 4, !SmartGuideCRC.isValid(raw, dataLength: 2) { return nil }
        return Int(raw[0]) | (Int(raw[1]) << 8)
    }

    /// xDrip+ `GluProService`: a run time of 0 or of 720 hours and more is not believed, the sensor then runs 336 hours.
    static func effectiveHours(_ reported: Int?) -> Int {
        guard let hours = reported, hours > 0, hours < SmartGuideConstants.maximumSessionHours else {
            return SmartGuideConstants.defaultSessionHours
        }
        return hours
    }
}

// MARK: - record access control point (2A52)

enum SmartGuideRACP {

    /// Report stored records whose time offset lies between the two values, both included (opcode 1, operator 4 = within range,
    /// filter 1 = time offset in minutes).
    static func reportRange(fromMinutes start: Int, toMinutes end: Int) -> [UInt8] {
        let low = UInt16(clamping: max(start, 0))
        let high = UInt16(clamping: max(end, 0))
        return [0x01, 0x04, 0x01, UInt8(low & 0xFF), UInt8(low >> 8), UInt8(high & 0xFF), UInt8(high >> 8)]
    }

    /// Report stored records from a time offset on (operator 3 = greater than or equal).
    static func reportFrom(minutes start: Int) -> [UInt8] {
        let low = UInt16(clamping: max(start, 0))
        return [0x01, 0x03, 0x01, UInt8(low & 0xFF), UInt8(low >> 8)]
    }

    /// Report the last record (operator 6).
    static let reportLast: [UInt8] = [0x01, 0x06]

    static let responseCodeSuccess = 1
    static let responseCodeNoRecords = 6

    enum Response: Equatable {
        /// Opcode 5: the number of records a report would hold.
        case count(Int)
        /// Opcode 6: the outcome of a request (1 = success, 6 = no records, anything else an error).
        case result(requestOpCode: Int, code: Int)

        var isSuccess: Bool {
            if case .result(_, let code) = self { return code == SmartGuideRACP.responseCodeSuccess }
            return false
        }

        var isNoRecords: Bool {
            if case .result(_, let code) = self { return code == SmartGuideRACP.responseCodeNoRecords }
            return false
        }
    }

    /// Opcode 5 (count, operator 0, then a 1, 2 or 4 byte number) and opcode 6 (operator 0, request opcode, response code).
    static func parse(_ raw: [UInt8]) -> Response? {
        guard raw.count >= 3, raw[0] == 5 || raw[0] == 6, raw[1] == 0 else { return nil }
        if raw[0] == 5 {
            switch raw.count - 2 {
            case 1:
                return .count(Int(raw[2]))
            case 2:
                return .count(Int(raw[2]) | (Int(raw[3]) << 8))
            case 4:
                return .count(Int(raw[2]) | (Int(raw[3]) << 8) | (Int(raw[4]) << 16) | (Int(raw[5]) << 24))
            default:
                return nil
            }
        }
        guard raw.count == 4 else { return nil }
        return .result(requestOpCode: Int(raw[2]), code: Int(raw[3]))
    }
}

// MARK: - CGM specific ops control point (2AAC)

/// xDrip+ always sends these commands with the end-to-end CRC.
enum SmartGuideOps {

    static let opCodeSetInterval: UInt8 = 0x01
    static let opCodeGetInterval: UInt8 = 0x02
    static let opCodeSetCalibration: UInt8 = 0x04
    /// Capillary whole blood (low nibble 1) at the finger (high nibble 1).
    static let typeAndLocationFingerCapillary: UInt8 = 0x11

    static func getInterval() -> [UInt8] {
        return SmartGuideCRC.appended([opCodeGetInterval])
    }

    /// xDrip+ has the call (`changeReportingPeriod`) but no screen that uses it, and so has the fork.
    static func setInterval(minutes: Int) -> [UInt8]? {
        guard minutes >= 0, minutes <= 255 else { return nil }
        return SmartGuideCRC.appended([opCodeSetInterval, UInt8(minutes)])
    }

    /// Calibration value (SFLOAT mg/dL), the time of the reference (minutes since the session start), type and location, the time
    /// the next calibration is due, the calibration data record number (0) and its status (0): 13 bytes with the CRC.
    static func calibration(glucoseMgdl: Int, calibrationTimeMinutes: Int, nextCalibrationMinutes: Int,
                            typeAndLocation: UInt8 = typeAndLocationFingerCapillary) -> [UInt8]? {
        guard let glucose = SmartGuideSFloat.encodeInteger(glucoseMgdl),
              calibrationTimeMinutes >= 0, calibrationTimeMinutes <= 0xFFFF,
              nextCalibrationMinutes >= 0, nextCalibrationMinutes <= 0xFFFF else { return nil }
        var packet: [UInt8] = [opCodeSetCalibration]
        packet.append(glucose[0])
        packet.append(glucose[1])
        packet.append(UInt8(calibrationTimeMinutes & 0xFF))
        packet.append(UInt8(calibrationTimeMinutes >> 8))
        packet.append(typeAndLocation)
        packet.append(UInt8(nextCalibrationMinutes & 0xFF))
        packet.append(UInt8(nextCalibrationMinutes >> 8))
        packet.append(contentsOf: [0, 0, 0])
        return SmartGuideCRC.appended(packet)
    }

    enum Response: Equatable {
        /// Opcode 3: the communication interval in minutes.
        case interval(minutes: Int)
        /// Opcode 28: the outcome of a request (1 = success).
        case result(requestOpCode: Int, code: Int)
        /// Any other response the parser knows the size of (alert levels, the calibration value read back).
        case other(opCode: Int)

        var isSuccess: Bool {
            if case .result(_, let code) = self { return code == 1 }
            return false
        }
    }

    /// Operand sizes of the responses Nordic's `CGMSpecificOpsControlPointDataCallback` reads (the CRC is optional).
    private static let operandSizes: [UInt8: Int] = [3: 1, 6: 10, 9: 2, 12: 2, 15: 2, 18: 2, 21: 2, 24: 2, 28: 2]

    static func parse(_ raw: [UInt8]) -> Response? {
        guard raw.count >= 2, let operand = operandSizes[raw[0]] else { return nil }
        guard raw.count == 1 + operand || raw.count == 1 + operand + 2 else { return nil }
        if raw.count == 1 + operand + 2, !SmartGuideCRC.isValid(raw, dataLength: 1 + operand) { return nil }
        switch raw[0] {
        case 3:
            return .interval(minutes: Int(raw[1]))
        case 28:
            return .result(requestOpCode: Int(raw[1]), code: Int(raw[2]))
        default:
            return .other(opCode: Int(raw[0]))
        }
    }
}
