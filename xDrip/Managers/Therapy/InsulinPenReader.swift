//
//  InsulinPenReader.swift
//  xdrip
//
//  Reads the dose log of a NovoPen 6 / NovoPen Echo Plus over NFC, after JugglucoNG's
//  `NovoPen` package (GPL-3.0, see THIRD_PARTY_NOTICES.md), itself a modification of xDrip+'s
//  OpenNov by JamOrHam: an NFC Forum Type 4 tag carrying IEEE 11073-20601 messages in a "PHD"
//  NDEF record. The protocol is written against a transport protocol so that everything but the
//  CoreNFC session itself is plain, testable code.
//
//  The second half of the file reads the two Bluetooth pens of xDrip+ (InPen and Pendiq 2.0, also
//  by JamOrHam, GPL-3.0) with CoreBluetooth and hands their doses to the same review and import.
//

import CommonCrypto
import CoreBluetooth
import CoreData
import Foundation
import os
import SwiftUI
#if canImport(CoreNFC)
import CoreNFC
#endif

// MARK: - Bytes

/// Big-endian reader over a byte array. Reading past the end throws, as ByteBuffer does.
struct PenByteReader {
    struct Underflow: Error {}

    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var remaining: Int { bytes.count - offset }

    mutating func u8() throws -> Int {
        guard remaining >= 1 else { throw Underflow() }
        defer { offset += 1 }
        return Int(bytes[offset])
    }

    mutating func u16() throws -> Int {
        let high = try u8()
        let low = try u8()
        return high << 8 | low
    }

    mutating func u32() throws -> Int64 {
        let high = try u16()
        let low = try u16()
        return Int64(high) << 16 | Int64(low)
    }

    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, remaining >= count else { throw Underflow() }
        defer { offset += count }
        return Array(bytes[offset..<(offset + count)])
    }

    /// A 16-bit length followed by that many bytes.
    mutating func indexed() throws -> [UInt8] {
        let count = try u16()
        return try take(count)
    }
}

extension Array where Element == UInt8 {
    mutating func appendU16(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendU32(_ value: Int64) {
        appendU16(Int(truncatingIfNeeded: value >> 16))
        appendU16(Int(truncatingIfNeeded: value))
    }

    mutating func appendIndexed(_ bytes: [UInt8]) {
        appendU16(bytes.count)
        append(contentsOf: bytes)
    }
}

// MARK: - Type 4 tag commands

/// The ISO 7816 commands of an NFC Forum Type 4 tag, as OpenNov's `T4Transceiver` sends them.
enum PenT4 {
    static let selectApplication: [UInt8] = [0x00, 0xA4, 0x04, 0x00, 0x07, 0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01, 0x00]
    static let selectContainer: [UInt8] = [0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x03]
    static let selectNDEF: [UInt8] = [0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04]
    static let containerSize = 15
    static let maximumReadSize = 255

    static func read(offset: Int, length: Int) -> [UInt8] {
        [0x00, 0xB0, UInt8(truncatingIfNeeded: offset >> 8), UInt8(truncatingIfNeeded: offset), UInt8(truncatingIfNeeded: length)]
    }

    /// One UPDATE BINARY. The first command carries the NDEF length (zero while more fragments
    /// follow); the closing command of a fragmented write only sets the real length.
    static func update(_ bytes: [UInt8], offset: Int, firstFragment: Bool, lastFragment: Bool) -> [UInt8] {
        let isFragment = offset > 0
        let hasLength = offset == 0 || firstFragment
        var command: [UInt8] = [0x00, 0xD6]
        command.appendU16(isFragment ? offset + 2 : 0)
        command.append(UInt8(truncatingIfNeeded: lastFragment ? 2 : bytes.count + (hasLength ? 2 : 0)))
        if hasLength { command.appendU16(firstFragment ? 0 : bytes.count) }
        if !lastFragment { command.append(contentsOf: bytes) }
        return command
    }

    /// The UPDATE BINARY commands that write `bytes` as the NDEF file with a tag accepting `mtu` bytes.
    static func updates(for bytes: [UInt8], mtu: Int) -> [[UInt8]] {
        let chunkSize = max(mtu - 7, 1)
        var commands: [[UInt8]] = []
        var offset = 0
        while offset < bytes.count {
            let count = min(bytes.count - offset, chunkSize)
            let chunk = Array(bytes[offset..<(offset + count)])
            commands.append(update(chunk, offset: offset, firstFragment: offset == 0 && offset + count < bytes.count, lastFragment: false))
            offset += count
        }
        if commands.count > 1 {
            commands.append(update(bytes, offset: 0, firstFragment: false, lastFragment: true))
        } else if commands.isEmpty {
            commands.append(update([], offset: 0, firstFragment: false, lastFragment: false))
        }
        return commands
    }

    /// The READ BINARY commands for `length` bytes from `offset`, at most `mtu` each.
    static func reads(offset: Int, length: Int, mtu: Int) -> [[UInt8]] {
        var commands: [[UInt8]] = []
        var position = offset
        var left = length
        while left > 0 {
            let count = min(left, max(mtu, 1))
            commands.append(read(offset: position, length: count))
            position += count
            left -= count
        }
        return commands
    }

    /// The data of a reply when its status word is 90 00.
    static func data(of reply: [UInt8]) -> [UInt8]? {
        guard reply.count >= 2, reply[reply.count - 2] == 0x90, reply[reply.count - 1] == 0x00 else { return nil }
        return Array(reply.dropLast(2))
    }
}

// MARK: - PHD link layer

/// The "PHD" NDEF record every message travels in (OpenNov `PHDll`).
struct PenPHD: Equatable {
    var sequence: Int
    var inner: [UInt8]

    private static let typeID: [UInt8] = Array("PHD".utf8)
    static let emptyNDEF: [UInt8] = [0xD0, 0x00, 0x00]

    func encode() -> [UInt8] {
        // MB | ME | SR | well-known type.
        var bytes: [UInt8] = [0xD1, UInt8(Self.typeID.count), UInt8(truncatingIfNeeded: inner.count + 1)]
        bytes.append(contentsOf: Self.typeID)
        bytes.append(UInt8(sequence & 15) | 0x80)
        bytes.append(contentsOf: inner)
        return bytes
    }

    static func parse(_ bytes: [UInt8]) -> PenPHD? {
        var reader = PenByteReader(bytes)
        do {
            let opcode = try reader.u8()
            let hasID = opcode & 0x08 != 0
            _ = try reader.u8()
            let payloadLength = try reader.u8() - 1
            let idLength = try hasID ? reader.u8() : 0
            let type = try reader.take(3)
            guard type == typeID, payloadLength >= 0 else { return nil }
            if hasID { _ = try reader.take(idLength) }
            let check = try reader.u8()
            let inner = try reader.take(payloadLength)
            return PenPHD(sequence: check & 15, inner: inner)
        } catch {
            return nil
        }
    }
}

// MARK: - IEEE 11073 messages

/// What one scan has learned from the pen so far (OpenNov `OpContext`).
struct PenContext {
    struct Association {
        var version: Int64
        var encoding: Int
        var nomenclature: Int64
        var functional: Int64
        var systemID: [UInt8]
    }

    struct Configuration {
        var id: Int
        var handle: Int
        var numberOfSegments: Int64 = -1
        var totalStoredEntries: Int64 = -1
        var unitCode: Int64 = -1

        /// International units, and a store the machine knows how to read.
        var isAsExpected: Bool { unitCode == 5472 && numberOfSegments >= 0 && totalStoredEntries >= 0 }
    }

    struct EventReport {
        var handle: Int
        var instance = -1
        var index: Int64 = -1
        var count = -1
    }

    struct Segment {
        var instance: Int
        var usage: Int64
        var isTypical: Bool
        var processed = false
    }

    /// One block of 12-byte dose records and the epoch second the pen's counter was pinned to.
    struct DoseBlock: Equatable {
        var referenceTime: Int64
        var raw: [UInt8]
    }

    var apduType: Int?
    var invokeID = -1
    var association: Association?
    var configuration: Configuration?
    var eventReport: EventReport?
    var segments: [Segment]?
    var transferAccepted: Bool?
    var serial: String?
    var doseBlocks: [DoseBlock] = []
    private(set) var referenceTime: Int64?

    /// The pen has no clock, only an uptime counter, so a dose time is "phone clock now minus
    /// counter now". It is pinned on the first report: reading the pair again for every block
    /// would land a second or two away each time and the doses of one scan would disagree.
    mutating func referenceTime(relativeTime: Int64, now: Date) -> Int64 {
        if let referenceTime { return referenceTime }
        let pinned = Int64(now.timeIntervalSince1970) - relativeTime
        referenceTime = pinned
        return pinned
    }
}

/// Parsing and building of the messages (OpenNov `Message` and its `mt` package).
enum PenMessage {
    static let associationRequest = 0xE200
    static let associationResponse = 0xE300
    static let releaseRequest = 0xE400
    static let releaseResponse = 0xE500
    static let abort = 0xE600
    static let presentation = 0xE700

    private static let apoep = 20601
    private static let confirmedEventReport = 0x0101
    private static let get = 0x0103
    private static let confirmedAction = 0x0107
    private static let responseConfirmedEventReport = 0x0201
    private static let responseGet = 0x0203
    private static let responseConfirmedAction = 0x0207
    private static let segmentGetInfo = 3085
    private static let segmentTriggerTransfer = 3100
    private static let notifyConfiguration = 3356
    private static let notifySegmentData = 3361
    private static let storeHandle = 256
    private static let attributeProductSpecification = 2349
    private static let attributeNumberOfSegments = 2385
    private static let attributeStoreUsage = 2372
    private static let attributeUnitCode = 2454
    private static let attributeSegmentMap = 2638
    private static let attributeSegmentUsage = 2427
    private static let attributeNumericObservation = 2646
    private static let attributeEnumObservation = 2662

    struct Parsed {
        var length: Int
        var invokeID = -1
        var closed = false
    }

    /// Reads one message into the context. nil when it is not an 11073 message at all.
    static func parse(_ payload: [UInt8], into context: inout PenContext, now: Date = Date()) -> Parsed? {
        var parsed = Parsed(length: payload.count)
        // An empty message is the pen saying "nothing yet"; the last APDU type stays in force.
        guard payload.count >= 4 else { return parsed }
        var reader = PenByteReader(payload)
        do {
            let type = try reader.u16()
            guard type & 0xff == 0, type >= associationRequest, type <= presentation else { return nil }
            _ = try reader.u16()
            context.apduType = type
            switch type {
            case associationRequest:
                context.association = try parseAssociation(&reader)
            case releaseResponse:
                parsed.closed = true
            case presentation:
                _ = try reader.u16()
                parsed.invokeID = try reader.u16()
                context.invokeID = parsed.invokeID
                let choice = try reader.u16()
                _ = try reader.u16()
                try parseData(choice: choice, reader: &reader, context: &context, now: now)
            default:
                break
            }
        } catch {
            // A truncated message keeps what it delivered before the cut.
        }
        return parsed
    }

    private static func parseAssociation(_ reader: inout PenByteReader) throws -> PenContext.Association? {
        _ = try reader.u32()
        let elements = try reader.u16()
        _ = try reader.u16()
        var association: PenContext.Association?
        for _ in 0..<elements {
            let proto = try reader.u16()
            let bytes = try reader.indexed()
            guard proto == apoep else { continue }
            var element = PenByteReader(bytes)
            let version = try element.u32()
            let encoding = try element.u16()
            let nomenclature = try element.u32()
            let functional = try element.u32()
            _ = try element.u32()
            let systemID = try element.indexed()
            association = PenContext.Association(version: version, encoding: encoding, nomenclature: nomenclature,
                                                 functional: functional, systemID: systemID)
        }
        return association
    }

    private static func parseData(choice: Int, reader: inout PenByteReader, context: inout PenContext, now: Date) throws {
        switch choice {
        case responseConfirmedAction:
            _ = try reader.u16()
            let action = try reader.u16()
            _ = try reader.u16()
            if action == segmentGetInfo {
                context.segments = try parseSegments(&reader)
            } else if action == segmentTriggerTransfer {
                let segment = try reader.u16()
                let response = try reader.u16()
                context.transferAccepted = segment != 0 && response == 0
            }
        case confirmedEventReport:
            let handle = try reader.u16()
            let relativeTime = try reader.u32()
            let event = try reader.u16()
            _ = try reader.u16()
            var report = PenContext.EventReport(handle: handle)
            if event == notifySegmentData {
                let reference = context.referenceTime(relativeTime: relativeTime, now: now)
                report.instance = try reader.u16()
                report.index = try reader.u32()
                report.count = try Int(reader.u32())
                _ = try reader.u16()
                _ = try reader.u16()
                let raw = try reader.take(PenDoseParser.recordSize * report.count)
                context.doseBlocks.append(PenContext.DoseBlock(referenceTime: reference, raw: raw))
                context.eventReport = report
            } else if event == notifyConfiguration {
                context.eventReport = report
                if let configuration = try parseConfiguration(&reader) { context.configuration = configuration }
            }
        case responseGet, get:
            _ = try reader.u16()
            let count = try reader.u16()
            _ = try reader.u16()
            for _ in 0..<count {
                let attribute = try parseAttribute(&reader)
                if attribute.type == attributeProductSpecification, let serial = try parseSerial(attribute.bytes) {
                    context.serial = serial
                }
            }
        default:
            break
        }
    }

    private static func parseAttribute(_ reader: inout PenByteReader) throws -> (type: Int, bytes: [UInt8], value: Int64) {
        let type = try reader.u16()
        let bytes = try reader.indexed()
        var value: Int64 = -1
        var valueReader = PenByteReader(bytes)
        if bytes.count == 4 {
            value = try valueReader.u32()
        } else if bytes.count == 2 {
            value = try Int64(valueReader.u16())
        }
        return (type, bytes, value)
    }

    private static func parseConfiguration(_ reader: inout PenByteReader) throws -> PenContext.Configuration? {
        let id = try reader.u16()
        let count = try reader.u16()
        _ = try reader.u16()
        var configuration: PenContext.Configuration?
        for _ in 0..<count {
            _ = try reader.u16()
            let handle = try reader.u16()
            let attributes = try reader.u16()
            _ = try reader.u16()
            for _ in 0..<attributes {
                var current = configuration ?? PenContext.Configuration(id: id, handle: handle)
                let attribute = try parseAttribute(&reader)
                switch attribute.type {
                case attributeNumberOfSegments: current.numberOfSegments = attribute.value
                case attributeStoreUsage: current.totalStoredEntries = attribute.value
                case attributeUnitCode: current.unitCode = attribute.value
                default: break
                }
                configuration = current
            }
        }
        return configuration
    }

    private static func parseSerial(_ bytes: [UInt8]) throws -> String? {
        var reader = PenByteReader(bytes)
        let count = try reader.u16()
        _ = try reader.u16()
        var serial: String?
        for _ in 0..<count {
            let type = try reader.u16()
            _ = try reader.u16()
            let text = try reader.indexed().filter { $0 != 0 }
            if type == 1 { serial = String(decoding: text, as: UTF8.self) }
        }
        return serial
    }

    private static func parseSegments(_ reader: inout PenByteReader) throws -> [PenContext.Segment] {
        let count = try reader.u16()
        _ = try reader.u16()
        var segments: [PenContext.Segment] = []
        for _ in 0..<count {
            let instance = try reader.u16()
            let attributes = try reader.u16()
            _ = try reader.u16()
            var usage: Int64 = -1
            var mapIsTypical = false
            for _ in 0..<attributes {
                let attribute = try parseAttribute(&reader)
                if attribute.type == attributeSegmentMap {
                    mapIsTypical = (try? segmentMapIsTypical(attribute.bytes)) ?? false
                } else if attribute.type == attributeSegmentUsage {
                    usage = attribute.value
                }
            }
            segments.append(PenContext.Segment(instance: instance, usage: usage, isTypical: usage >= 0 && mapIsTypical))
        }
        return segments
    }

    /// The layout the dose parser understands: a numeric dose, then two enumerations.
    private static func segmentMapIsTypical(_ bytes: [UInt8]) throws -> Bool {
        var reader = PenByteReader(bytes)
        _ = try reader.u16()
        let count = try reader.u16()
        _ = try reader.u16()
        var entries: [(metric: Int, object: Int, value: Int)] = []
        for _ in 0..<count {
            _ = try reader.u16()
            let metric = try reader.u16()
            let object = try reader.u16()
            _ = try reader.u16()
            _ = try reader.u16()
            let length = try reader.u16()
            var value = 0
            if length == 4 {
                value = try reader.u16()
                _ = try reader.u16()
            } else {
                _ = try reader.take(length)
            }
            entries.append((metric, object, value))
        }
        return entries.count == 3
            && entries[0].object == 13313 && entries[0].metric == 130 && entries[0].value == attributeNumericObservation
            && entries[1].object == 13314 && entries[1].metric == 130 && entries[1].value == attributeEnumObservation
            && entries[2].object == 61440 && entries[2].metric == 130 && entries[2].value == attributeEnumObservation
    }

    // Building

    private static func apdu(_ type: Int, _ payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU16(type)
        bytes.appendIndexed(payload)
        return bytes
    }

    private static func data(invokeID: Int, choice: Int, _ payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU16(payload.count + 6)
        bytes.appendU16(invokeID)
        bytes.appendU16(choice)
        bytes.appendIndexed(payload)
        return apdu(presentation, bytes)
    }

    /// Accepts the association as a manager, echoing the pen's own protocol parameters.
    static func associationResponse(to association: PenContext.Association) -> [UInt8] {
        var element: [UInt8] = []
        element.appendU32(association.version)
        element.appendU16(association.encoding)
        element.appendU32(association.nomenclature)
        element.appendU32(association.functional)
        element.appendU32(0x8000_0000)
        element.appendIndexed(association.systemID)
        element.appendU16(0)
        element.appendU32(0)
        element.appendU16(0)
        element.appendU16(0)
        var body: [UInt8] = []
        body.appendU16(3)
        body.appendU16(apoep)
        body.appendIndexed(element)
        return apdu(associationResponse, body)
    }

    static func acceptConfiguration(_ context: PenContext) -> [UInt8]? {
        guard let configuration = context.configuration else { return nil }
        var request: [UInt8] = []
        request.appendU16(0)
        request.appendU32(0)
        request.appendU16(notifyConfiguration)
        request.appendU16(4)
        request.appendU16(configuration.id)
        request.appendU16(0)
        return data(invokeID: context.invokeID, choice: responseConfirmedEventReport, request)
    }

    static func askInformation(_ context: PenContext) -> [UInt8]? {
        guard context.configuration != nil, let report = context.eventReport else { return nil }
        var arguments: [UInt8] = []
        arguments.appendU16(report.handle)
        arguments.appendU16(0)
        arguments.appendU16(0)
        return data(invokeID: context.invokeID, choice: get, arguments)
    }

    private static func action(_ context: PenContext, type: Int, arguments: [UInt8]) -> [UInt8]? {
        guard context.configuration != nil else { return nil }
        var body: [UInt8] = []
        body.appendU16(storeHandle)
        body.appendU16(type)
        body.appendIndexed(arguments)
        return data(invokeID: context.invokeID, choice: confirmedAction, body)
    }

    /// Asks which segments the dose store holds.
    static func askSegments(_ context: PenContext) -> [UInt8]? {
        action(context, type: segmentGetInfo, arguments: [0x00, 0x01, 0x00, 0x02, 0x00, 0x00])
    }

    static func startTransfer(_ context: PenContext, segment: Int) -> [UInt8]? {
        var arguments: [UInt8] = []
        arguments.appendU16(segment)
        return action(context, type: segmentTriggerTransfer, arguments: arguments)
    }

    /// Confirms one block of doses, which makes the pen send the next.
    static func confirmTransfer(_ context: PenContext, invokeID: Int, instance: Int, index: Int, count: Int) -> [UInt8]? {
        guard context.configuration != nil else { return nil }
        var request: [UInt8] = []
        request.appendU16(storeHandle)
        request.appendU32(0xFFFF_FFFF)
        request.appendU16(notifySegmentData)
        request.appendU16(12)
        request.appendU16(instance)
        request.appendU16(0)
        request.appendU16(index)
        request.appendU16(0)
        request.appendU16(count)
        request.append(0)
        request.append(0x80)
        return data(invokeID: invokeID, choice: responseConfirmedEventReport, request)
    }

    static let closeDown: [UInt8] = [0xE4, 0x00, 0x00, 0x02, 0x00, 0x00]
}

// MARK: - State machine

/// The conversation with the pen (OpenNov `Machine`): associate, accept the configuration, ask
/// for the serial number, list the store's segments, then pull dose blocks until done.
struct PenMachine {
    enum Step: Equatable {
        /// Write this message (possibly empty), then read the pen's answer.
        case writeRead([UInt8])
        case done
    }

    private enum State { case awaitAssociation, awaitConfiguration, askInformation, awaitInformation, awaitStorageInfo, awaitTransferConfirm, awaitLogData, awaitCloseDown }

    private static let maximumRequests = 100

    private(set) var context = PenContext()
    private var state = State.awaitAssociation
    private var requestCount = 0
    private var currentSegmentCount: Int64 = -1
    /// True when every dose of the newest block was imported before: the pen sends its newest
    /// doses first, so the rest of the log is known and the read can stop.
    var isFullyImported: (_ serial: String, _ block: PenContext.DoseBlock) -> Bool = { _, _ in false }
    var now: () -> Date = { Date() }

    mutating func process(_ payload: [UInt8]) -> Step {
        guard let message = PenMessage.parse(payload, into: &context, now: now()),
              let type = context.apduType, type != PenMessage.abort else { return .done }
        if type == PenMessage.releaseRequest { return closeDown() }

        switch state {
        case .awaitAssociation:
            guard let association = context.association, association.systemID.count == 8 else { return .done }
            state = .awaitConfiguration
            return .writeRead(PenMessage.associationResponse(to: association))
        case .awaitConfiguration:
            guard let configuration = context.configuration, configuration.isAsExpected else { return .done }
            state = .askInformation
            return step(PenMessage.acceptConfiguration(context))
        case .askInformation:
            state = .awaitInformation
            return step(PenMessage.askInformation(context))
        case .awaitInformation:
            guard context.serial != nil else { return step(PenMessage.askInformation(context)) }
            state = .awaitStorageInfo
            return step(PenMessage.askSegments(context))
        case .awaitStorageInfo:
            return nextSegment()
        case .awaitTransferConfirm:
            if message.length != 0 {
                guard context.transferAccepted == true else { return nextSegment() }
                context.transferAccepted = nil
                state = .awaitLogData
            }
            return .writeRead([])
        case .awaitLogData:
            guard message.length != 0 else { return .writeRead([]) }
            guard let report = context.eventReport else { return .done }
            if let serial = context.serial, serial.count > 3,
               report.count == 0 || context.doseBlocks.last.map({ isFullyImported(serial, $0) }) == true {
                return closeDown()
            }
            if currentSegmentCount == report.index + Int64(report.count) {
                markProcessed(report.instance)
                if context.segments?.contains(where: { !$0.processed }) == true { return nextSegment() }
            }
            return step(PenMessage.confirmTransfer(context, invokeID: message.invokeID, instance: report.instance,
                                                   index: Int(report.index), count: report.count))
        case .awaitCloseDown:
            return .done
        }
    }

    /// The read ran to its close-down rather than being cut short.
    var finishedNormally: Bool { state == .awaitCloseDown }

    private func step(_ payload: [UInt8]?) -> Step { payload.map(Step.writeRead) ?? .done }

    private mutating func closeDown() -> Step {
        state = .awaitCloseDown
        return .writeRead(PenMessage.closeDown)
    }

    private mutating func markProcessed(_ instance: Int) {
        guard let segments = context.segments else { return }
        context.segments = segments.map { segment in
            var segment = segment
            if segment.instance == instance { segment.processed = true }
            return segment
        }
    }

    private mutating func nextSegment() -> Step {
        requestCount += 1
        // A store that is not one typical segment is a pen this reader does not know.
        guard requestCount <= Self.maximumRequests, let segments = context.segments,
              segments.count == 1, segments.allSatisfy(\.isTypical) else { return .done }
        state = .awaitTransferConfirm
        guard let segment = segments.first(where: { !$0.processed }) else { return closeDown() }
        currentSegmentCount = segment.usage
        return step(PenMessage.startTransfer(context, segment: segment.instance))
    }
}

// MARK: - Session

/// Sends one command APDU and returns the reply with its two status bytes.
protocol PenTransport {
    func transceive(_ command: [UInt8]) async throws -> [UInt8]
}

/// Runs the whole read over a transport (OpenNov `OpenNov.processTag` with its link layer helpers).
struct PenSession {
    private static let maximumErrors = 3
    private static let maximumTransactions = 200
    private static let maximumRetries = 3

    let transport: PenTransport
    private var maximumRead = 0
    private var maximumWrite = 0
    private var sequence = 0
    /// True once the tag answered the NDEF application select: only then is it a pen at all.
    private(set) var spokeProtocol = false

    init(transport: PenTransport) { self.transport = transport }

    private func okay(_ command: [UInt8]) async throws -> [UInt8]? {
        PenT4.data(of: try await transport.transceive(command))
    }

    private mutating func select() async throws -> Bool {
        guard try await okay(PenT4.selectApplication) != nil else { return false }
        spokeProtocol = true
        guard try await okay(PenT4.selectContainer) != nil,
              let container = try await okay(PenT4.read(offset: 0, length: PenT4.containerSize)),
              container.count == PenT4.containerSize else { return false }
        maximumRead = Int(container[3]) << 8 | Int(container[4])
        maximumWrite = Int(container[5]) << 8 | Int(container[6])
        return try await okay(PenT4.selectNDEF) != nil
    }

    private func write(_ bytes: [UInt8]) async throws {
        for command in PenT4.updates(for: bytes, mtu: maximumWrite) {
            guard try await okay(command) != nil else { return }
        }
    }

    /// The NDEF file: its two length bytes, then the content in reads the tag allows.
    private func read() async throws -> [UInt8]? {
        attempts: for _ in 0..<Self.maximumRetries {
            guard let lengthBytes = try await okay(PenT4.read(offset: 0, length: 2)), lengthBytes.count == 2 else { continue }
            let length = Int(lengthBytes[0]) << 8 | Int(lengthBytes[1])
            var content: [UInt8] = []
            for command in PenT4.reads(offset: 2, length: length, mtu: min(PenT4.maximumReadSize, maximumRead)) {
                var part: [UInt8]?
                for retry in 0..<Self.maximumRetries {
                    if retry > 0 { try await Task.sleep(nanoseconds: 50_000_000) }
                    part = try await okay(command)
                    if part != nil { break }
                }
                guard let part else { continue attempts }
                content.append(contentsOf: part)
            }
            if content.count == length { return content }
        }
        return nil
    }

    /// Reads the pen. The machine comes back with whatever arrived, also when the tag was lost
    /// part way: the pen sends its newest doses first, so a partial read is still the useful part.
    mutating func run(machine: inout PenMachine) async {
        do {
            guard try await select() else { return }
            var errors = 0
            var transactions = 0
            while errors < Self.maximumErrors, transactions < Self.maximumTransactions {
                transactions += 1
                guard let file = try await read(), let record = PenPHD.parse(file), record.sequence == sequence else {
                    errors += 1
                    continue
                }
                // Acknowledge by emptying the NDEF file, then answer.
                try await write(PenPHD.emptyNDEF)
                guard case .writeRead(let payload) = machine.process(record.inner) else { return }
                try await write(PenPHD(sequence: sequence + 1, inner: payload).encode())
                sequence = (sequence + 2) & 0x0F
            }
        } catch {
            // Tag lost or session closed: keep what was read.
        }
    }
}

// MARK: - Doses

/// One dose of the pen's log (JugglucoNG `PenDose`).
struct PenDose: Codable, Equatable, Identifiable {
    /// The pen's own counter at the dose: its identity, the same on every scan.
    let relativeSeconds: Int64
    /// Epoch second, from the anchor this scan pinned.
    let timestampSeconds: Int64
    /// Tenths of a unit, as the pen stores the amount.
    let tenths: Int
    /// Non-zero when the pen flagged something about the dose.
    let flags: Int
    /// A small dose just before a real one: an air shot, not therapy.
    var priming = false

    var id: Int64 { relativeSeconds }
    var units: Double { Double(tenths) / 10 }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(timestampSeconds)) }
}

/// Decodes the 12-byte dose records (JugglucoNG `PenDoseParser`):
/// 0..3 relative time, 4..5 marker FF 00, 6..7 tenths of a unit, 8..10 marker 08 00 00, 11 flags.
/// A record failing a marker is skipped, never guessed at.
enum PenDoseParser {
    static let recordSize = 12
    static let maximumAgeSeconds: Int64 = 100 * 24 * 60 * 60
    private static let maximumTenths = 600
    private static let primingMaximumTenths = 20
    private static let primingWindowSeconds: Int64 = 60

    static func parse(_ block: PenContext.DoseBlock, nowSeconds: Int64) -> [PenDose] {
        var doses: [PenDose] = []
        var offset = 0
        while offset + recordSize <= block.raw.count {
            defer { offset += recordSize }
            let record = Array(block.raw[offset..<(offset + recordSize)])
            guard record[4] == 0xFF, record[5] == 0x00, record[8] == 0x08, record[9] == 0x00, record[10] == 0x00 else { continue }
            let relative = Int64(record[0]) << 24 | Int64(record[1]) << 16 | Int64(record[2]) << 8 | Int64(record[3])
            let tenths = Int(record[6]) << 8 | Int(record[7])
            guard tenths > 0, tenths <= maximumTenths else { continue }
            let timestamp = block.referenceTime + relative
            guard timestamp >= nowSeconds - maximumAgeSeconds, timestamp <= nowSeconds else { continue }
            doses.append(PenDose(relativeSeconds: relative, timestampSeconds: timestamp, tenths: tenths, flags: Int(record[11])))
        }
        return markPriming(doses.sorted { $0.timestampSeconds < $1.timestampSeconds })
    }

    /// The doses of one scan, oldest first, without the overlap between blocks.
    static func merge(_ blocks: [PenContext.DoseBlock], nowSeconds: Int64) -> [PenDose] {
        var byCounter: [Int64: PenDose] = [:]
        for block in blocks {
            for dose in parse(block, nowSeconds: nowSeconds) {
                var dose = dose
                dose.priming = false
                byCounter[dose.relativeSeconds] = dose
            }
        }
        return markPriming(byCounter.values.sorted { $0.timestampSeconds < $1.timestampSeconds })
    }

    /// Priming shots are flagged, not dropped: the review lets the person decide.
    private static func markPriming(_ sorted: [PenDose]) -> [PenDose] {
        sorted.indices.map { index in
            var dose = sorted[index]
            if index + 1 < sorted.count {
                let gap = sorted[index + 1].timestampSeconds - dose.timestampSeconds
                dose.priming = dose.tenths <= primingMaximumTenths && gap >= 0 && gap <= primingWindowSeconds
            }
            return dose
        }
    }
}

// MARK: - Known pens

/// What the app remembers about one pen between scans.
struct InsulinPen: Codable, Equatable, Identifiable {
    let serial: String
    /// `InsulinProfile` raw value; nil until chosen.
    var insulin: String?
    var addedAt: Date
    var lastScanAt: Date?
    /// The pen counter of the newest dose reviewed. Doses at or below it are not offered again.
    var cursor: Int64 = 0
    var importedCount = 0

    // A Bluetooth pen (InPen, Pendiq) also keeps these; an NFC pen leaves them empty. The serial of such a pen is
    // `<kind>:<peripheral identifier>`.
    var kind: BluetoothPenKind?
    /// The CoreBluetooth identifier the pen is reconnected by.
    var peripheral: UUID?
    var name: String?
    /// The InPen's advertisement bytes 10...13, which its pairing packet is made from.
    var advertisementFlags: [UInt8]?
    /// Where the next read starts: the pen's own record counter (an InPen's index, a Pendiq's newest dose time).
    /// `cursor` is how far the person reviewed; the doses between the two wait in `pending`.
    var readCursor: Int64?
    var pending: [PenDose]?
    var battery: Int?
    var remainingUnits: Double?

    var id: String { serial }
    var displayName: String { name ?? kind?.title ?? serial }
    var profile: InsulinProfile? { insulin.flatMap(InsulinProfile.init(rawValue:)) }

    /// What only a Bluetooth read changes, taken from the stored record so that a screen holding an older copy of the pen
    /// does not write back what a read left meanwhile.
    mutating func adoptBluetoothState(of stored: InsulinPen) {
        readCursor = stored.readCursor
        pending = stored.pending
        battery = stored.battery
        remainingUnits = stored.remainingUnits
        advertisementFlags = stored.advertisementFlags
        peripheral = stored.peripheral
        name = stored.name
        kind = stored.kind
    }
    /// A pen filled with a basal or premixed insulin logs basal injections.
    var isBasal: Bool { profile?.isBasal ?? false }
}

enum InsulinPenStore {
    static let key = "experimentalInsulinPens"

    static func pens(defaults: UserDefaults = .standard) -> [InsulinPen] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([InsulinPen].self, from: data)) ?? []
    }

    static func save(_ pen: InsulinPen, defaults: UserDefaults = .standard) {
        var pens = pens(defaults: defaults).filter { $0.serial != pen.serial }
        pens.append(pen)
        if let data = try? JSONEncoder().encode(pens.sorted { $0.addedAt < $1.addedAt }) { defaults.set(data, forKey: key) }
    }

    static func remove(serial: String, defaults: UserDefaults = .standard) {
        let pens = pens(defaults: defaults).filter { $0.serial != serial }
        if let data = try? JSONEncoder().encode(pens) { defaults.set(data, forKey: key) }
    }

    static func pen(serial: String, defaults: UserDefaults = .standard) -> InsulinPen? {
        pens(defaults: defaults).first { $0.serial == serial }
    }
}

/// Decides what a scan offers for review and what an import writes.
/// An insulin treatment somebody wrote down themselves, before the pen was read.
struct ManualInsulinEntry: Equatable {
    /// Position in the caller's list.
    let id: Int
    let timestampSeconds: Int64
    let units: Double
    /// The insulin it names, or the default insulin of its kind.
    let insulin: InsulinProfile?
}

/// One hand-written entry the pen has now confirmed: it keeps its row and takes the dose's time.
struct PenManualMerge: Equatable {
    let entryID: Int
    let doseRelativeSeconds: Int64
    let timestampSeconds: Int64
}

/// JugglucoNG `PenManualMergePlanner`: writing a dose down and injecting it a minute later is one
/// injection with two records. The n-th injection on the pen is taken for the n-th hand-written
/// entry of the pen's insulin, and the amount decides: at the first pair whose amounts differ, or
/// that sit more than 15 minutes apart, the order is no longer trusted and the rest is matched
/// pairwise (closest first, same amount, each side once). Air shots are left out before the walk;
/// a pen without a known insulin merges nothing.
enum PenManualMergePlanner {
    static let matchWindowSeconds: Int64 = 15 * 60

    struct Plan: Equatable {
        var merges: [PenManualMerge] = []
        /// Where the order stopped lining up; nil when it held.
        var alignmentBreak: Int?
    }

    static func plan(doses: [PenDose], entries: [ManualInsulinEntry], penInsulin: InsulinProfile?) -> Plan {
        guard let penInsulin else { return Plan() }
        let injections = doses.filter { !$0.priming }.sorted { $0.timestampSeconds < $1.timestampSeconds }
        guard let first = injections.first, let last = injections.last, !entries.isEmpty else { return Plan() }
        let from = first.timestampSeconds - matchWindowSeconds, to = last.timestampSeconds + matchWindowSeconds
        let candidates = entries.filter { (from...to).contains($0.timestampSeconds) && $0.insulin == penInsulin }
            .sorted { ($0.timestampSeconds, $0.id) < ($1.timestampSeconds, $1.id) }
        guard !candidates.isEmpty else { return Plan() }

        var plan = Plan()
        var walked = 0
        while walked < injections.count, walked < candidates.count {
            let dose = injections[walked], entry = candidates[walked]
            if tenths(entry.units) != dose.tenths || abs(entry.timestampSeconds - dose.timestampSeconds) > matchWindowSeconds {
                plan.alignmentBreak = walked
                break
            }
            plan.merges.append(merge(dose, entry))
            walked += 1
        }
        if plan.alignmentBreak != nil {
            plan.merges += pairwise(Array(injections.dropFirst(walked)), Array(candidates.dropFirst(walked)))
        }
        return plan
    }

    private static func pairwise(_ doses: [PenDose], _ entries: [ManualInsulinEntry]) -> [PenManualMerge] {
        var pairs: [(apart: Int64, dose: PenDose, entry: ManualInsulinEntry)] = []
        for dose in doses {
            for entry in entries {
                let apart = abs(entry.timestampSeconds - dose.timestampSeconds)
                if apart <= matchWindowSeconds, tenths(entry.units) == dose.tenths { pairs.append((apart, dose, entry)) }
            }
        }
        pairs.sort { ($0.apart, $0.entry.id) < ($1.apart, $1.entry.id) }
        var claimedDoses = Set<Int64>(), claimedEntries = Set<Int>()
        var merges: [PenManualMerge] = []
        for pair in pairs where !claimedDoses.contains(pair.dose.relativeSeconds) && !claimedEntries.contains(pair.entry.id) {
            claimedDoses.insert(pair.dose.relativeSeconds)
            claimedEntries.insert(pair.entry.id)
            merges.append(merge(pair.dose, pair.entry))
        }
        return merges.sorted { $0.timestampSeconds < $1.timestampSeconds }
    }

    private static func merge(_ dose: PenDose, _ entry: ManualInsulinEntry) -> PenManualMerge {
        PenManualMerge(entryID: entry.id, doseRelativeSeconds: dose.relativeSeconds, timestampSeconds: dose.timestampSeconds)
    }

    /// Doses come off the pen in tenths of a unit; compare them there.
    private static func tenths(_ units: Double) -> Int { Int((units * 10).rounded()) }
}

enum InsulinPenImport {
    /// How far a logged treatment may sit from the pen dose it stands for (JugglucoNG's window).
    static let matchWindowSeconds: TimeInterval = 300
    /// `enteredBy` of imported doses, so they are never taken for hand-written ones.
    static let enteredBy = "Insulin pen"

    struct Candidate: Identifiable, Equatable {
        let dose: PenDose
        /// An insulin treatment of the same size is already logged next to it.
        let alreadyLogged: Bool
        /// The hand-written entry this dose confirms: ticked, that entry takes the pen's time
        /// instead of a second treatment being added.
        var mergesWith: Date? = nil

        var id: Int64 { dose.id }
        /// Air shots and doses that are already in the log start unticked; a confirmed entry
        /// starts ticked, as JugglucoNG merges it.
        var preselected: Bool { mergesWith != nil || (!dose.priming && !alreadyLogged) }
    }

    /// The doses offered for review and the hand-written treatment each confirmed dose would update.
    struct Review {
        var candidates: [Candidate]
        var merges: [Int64: TreatmentEntry]
    }

    /// Candidates for `doses` (past the pen's cursor, all of them for a full read), marked when already logged
    /// or when they confirm a hand-written entry (JugglucoNG's manual merge). The same for an NFC scan, a
    /// Bluetooth read and the automatic import.
    static func review(doses: [PenDose], pen: InsulinPen, fullRead: Bool, coreDataManager: CoreDataManager?,
                       defaults: UserDefaults = .standard) -> Review {
        let logged = coreDataManager.map { loggedInsulin(around: doses, coreDataManager: $0) } ?? []
        var offered = candidates(doses: doses, cursor: pen.cursor, fullRead: fullRead, logged: logged)
        var merges: [Int64: TreatmentEntry] = [:]
        if let coreDataManager {
            let dosesOffered = offered.map(\.dose)
            let manual = manualEntries(around: dosesOffered, coreDataManager: coreDataManager, defaults: defaults)
            let plan = PenManualMergePlanner.plan(doses: dosesOffered, entries: manual.map(\.entry), penInsulin: pen.profile)
            for merge in plan.merges where manual.indices.contains(merge.entryID) {
                merges[merge.doseRelativeSeconds] = manual[merge.entryID].treatment
            }
            offered = offered.map { candidate in
                var candidate = candidate
                candidate.mergesWith = merges[candidate.dose.relativeSeconds]?.date
                return candidate
            }
        }
        return Review(candidates: offered, merges: merges)
    }

    /// Doses past the pen's cursor (all of them for a full read), newest first.
    static func candidates(doses: [PenDose], cursor: Int64, fullRead: Bool,
                           logged: [(date: Date, units: Double)]) -> [Candidate] {
        doses.filter { fullRead || $0.relativeSeconds > cursor }
            .sorted { $0.timestampSeconds > $1.timestampSeconds }
            .map { dose in
                Candidate(dose: dose, alreadyLogged: logged.contains { entry in
                    abs(entry.date.timeIntervalSince(dose.date)) <= matchWindowSeconds && Int((entry.units * 10).rounded()) == dose.tenths
                })
            }
    }

    /// True when every dose of the block is at or below the cursor, so nothing older is new.
    static func isFullyImported(_ block: PenContext.DoseBlock, cursor: Int64) -> Bool {
        guard cursor > 0, block.raw.count >= PenDoseParser.recordSize else { return false }
        return stride(from: 0, to: block.raw.count - PenDoseParser.recordSize + 1, by: PenDoseParser.recordSize).allSatisfy { offset in
            let relative = Int64(block.raw[offset]) << 24 | Int64(block.raw[offset + 1]) << 16
                | Int64(block.raw[offset + 2]) << 8 | Int64(block.raw[offset + 3])
            return relative <= cursor
        }
    }

    /// The notes of an imported dose: the insulin's short name, which is how a treatment names
    /// its insulin, or a plain marker for a pen whose insulin was not chosen.
    static func notes(for pen: InsulinPen) -> String? {
        pen.profile?.shortName
    }

    /// Writes the chosen doses as treatments and moves the pen's cursor past everything reviewed.
    @discardableResult
    static func write(_ doses: [PenDose], reviewed: [PenDose], pen: InsulinPen, coreDataManager: CoreDataManager,
                      defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let context = coreDataManager.mainManagedObjectContext
        for dose in doses {
            _ = TreatmentEntry(date: dose.date, value: dose.units,
                               treatmentType: pen.isBasal ? .BasalInjection : .Insulin,
                               nightscoutEventType: pen.isBasal ? ConstantsNightscout.noteEventType : nil,
                               enteredBy: enteredBy, notes: notes(for: pen), nsManagedObjectContext: context)
        }
        guard doses.isEmpty || coreDataManager.saveChanges() else { return false }
        var pen = pen
        if let stored = InsulinPenStore.pen(serial: pen.serial, defaults: defaults) { pen.adoptBluetoothState(of: stored) }
        pen.cursor = max(pen.cursor, reviewed.map(\.relativeSeconds).max() ?? 0)
        // A Bluetooth pen's doses wait in its record until they are reviewed: what was reviewed is no longer waiting.
        if let waiting = pen.pending {
            let rest = waiting.filter { $0.relativeSeconds > pen.cursor }
            pen.pending = rest.isEmpty ? nil : rest
        }
        pen.importedCount += doses.count
        pen.lastScanAt = now
        InsulinPenStore.save(pen, defaults: defaults)
        if !doses.isEmpty { defaults.nightscoutSyncRequired = true }
        return true
    }

    /// Insulin treatments around the scanned doses, for the "already logged" check.
    /// Hand-written insulin treatments around the doses (not imported by a pen or another app),
    /// with the insulin each names or its kind's default.
    static func manualEntries(around doses: [PenDose], coreDataManager: CoreDataManager,
                              defaults: UserDefaults = .standard) -> [(entry: ManualInsulinEntry, treatment: TreatmentEntry)] {
        guard let first = doses.map(\.date).min(), let last = doses.map(\.date).max() else { return [] }
        let window = TimeInterval(PenManualMergePlanner.matchWindowSeconds)
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND date <= %@ AND (treatmentdeleted == NO OR treatmentdeleted == nil) AND treatmentType IN %@",
            first.addingTimeInterval(-window) as NSDate, last.addingTimeInterval(window) as NSDate,
            [TreatmentType.Insulin.rawValue, TreatmentType.BasalInjection.rawValue])
        let model = ExperimentalPredictionModel(defaults: defaults)
        let treatments = ((try? coreDataManager.mainManagedObjectContext.fetch(request)) ?? [])
            .filter { $0.enteredBy == nil || $0.enteredBy == ConstantsHomeView.applicationName }
        return treatments.enumerated().map { offset, treatment in
            let insulin = InsulinProfile.matching(notes: treatment.notes)
                ?? (treatment.treatmentType == .BasalInjection ? model.basalInsulin : model.bolusInsulin)
            return (ManualInsulinEntry(id: offset, timestampSeconds: Int64(treatment.date.timeIntervalSince1970.rounded()),
                                       units: treatment.value, insulin: insulin), treatment)
        }
    }

    /// Gives a confirmed entry the pen's time and names the pen's insulin in it.
    @discardableResult
    static func applyMerges(_ merges: [(treatment: TreatmentEntry, dose: PenDose)], pen: InsulinPen,
                            coreDataManager: CoreDataManager) -> Bool {
        guard !merges.isEmpty else { return true }
        for (treatment, dose) in merges {
            treatment.date = dose.date
            if InsulinProfile.matching(notes: treatment.notes) == nil, let name = notes(for: pen) {
                treatment.notes = [treatment.notes, name].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
            }
            treatment.uploaded = false
        }
        guard coreDataManager.saveChanges() else { return false }
        UserDefaults.standard.nightscoutSyncRequired = true
        return true
    }

    static func loggedInsulin(around doses: [PenDose], coreDataManager: CoreDataManager) -> [(date: Date, units: Double)] {
        guard let first = doses.map(\.date).min(), let last = doses.map(\.date).max() else { return [] }
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND date <= %@ AND (treatmentdeleted == NO OR treatmentdeleted == nil) AND treatmentType IN %@",
            first.addingTimeInterval(-matchWindowSeconds) as NSDate, last.addingTimeInterval(matchWindowSeconds) as NSDate,
            [TreatmentType.Insulin.rawValue, TreatmentType.BasalInjection.rawValue])
        let entries = (try? coreDataManager.mainManagedObjectContext.fetch(request)) ?? []
        return entries.map { (date: $0.date, units: $0.value) }
    }
}

// MARK: - CoreNFC

/// What a scan ended with.
enum InsulinPenScanResult {
    case read(serial: String, doses: [PenDose], complete: Bool)
    /// A tag answered, but it is not a pen or the read brought nothing usable.
    case failed
    case cancelled
    case unavailable
}

#if canImport(CoreNFC)
/// One NFC reader session for one pen.
final class InsulinPenScanner: NSObject, NFCTagReaderSessionDelegate {
    private struct TagTransport: PenTransport {
        let tag: NFCISO7816Tag

        func transceive(_ command: [UInt8]) async throws -> [UInt8] {
            guard let apdu = NFCISO7816APDU(data: Data(command)) else { throw PenByteReader.Underflow() }
            let (data, sw1, sw2) = try await tag.sendCommand(apdu: apdu)
            return Array(data) + [sw1, sw2]
        }
    }

    private var session: NFCTagReaderSession?
    private var continuation: CheckedContinuation<InsulinPenScanResult, Never>?
    private var cursorForSerial: (String) -> Int64 = { _ in 0 }
    private var finished = false

    static var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    /// Shows the system NFC sheet and reads the first pen held to the phone.
    /// - parameter cursor: the newest imported counter of a known pen, which lets the read stop early; 0 reads everything.
    @MainActor
    func scan(cursor: @escaping (String) -> Int64) async -> InsulinPenScanResult {
        guard NFCTagReaderSession.readingAvailable,
              let session = NFCTagReaderSession(pollingOption: [.iso14443], delegate: self, queue: .main) else { return .unavailable }
        cursorForSerial = cursor
        finished = false
        session.alertMessage = ExperimentalTexts.text("pen.hold", "Hold the top of the iPhone to the pen's dose display and keep it there until the read finishes.")
        self.session = session
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            session.begin()
        }
    }

    private func finish(_ result: InsulinPenScanResult) {
        guard !finished else { return }
        finished = true
        continuation?.resume(returning: result)
        continuation = nil
        session = nil
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        finish(.cancelled)
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let first = tags.first, case .iso7816(let tag) = first else {
            session.invalidate(errorMessage: ExperimentalTexts.text("pen.notAPen", "This is not a supported insulin pen."))
            finish(.failed)
            return
        }
        Task { @MainActor in
            do {
                try await session.connect(to: first)
            } catch {
                session.invalidate(errorMessage: ExperimentalTexts.text("pen.readFailed", "The pen could not be read. Try again and hold the phone still."))
                self.finish(.failed)
                return
            }
            var machine = PenMachine()
            let cursor = self.cursorForSerial
            machine.isFullyImported = { serial, block in InsulinPenImport.isFullyImported(block, cursor: cursor(serial)) }
            var penSession = PenSession(transport: TagTransport(tag: tag))
            await penSession.run(machine: &machine)

            let context = machine.context
            let doses = PenDoseParser.merge(context.doseBlocks, nowSeconds: Int64(Date().timeIntervalSince1970))
            if let serial = context.serial, penSession.spokeProtocol, !context.doseBlocks.isEmpty || machine.finishedNormally {
                session.alertMessage = ExperimentalTexts.text("pen.done", "Pen read.")
                session.invalidate()
                self.finish(.read(serial: serial, doses: doses, complete: machine.finishedNormally))
            } else {
                session.invalidate(errorMessage: penSession.spokeProtocol
                    ? ExperimentalTexts.text("pen.readFailed", "The pen could not be read. Try again and hold the phone still.")
                    : ExperimentalTexts.text("pen.notAPen", "This is not a supported insulin pen."))
                self.finish(.failed)
            }
        }
    }
}
#endif

// MARK: - Bluetooth pens (xDrip+ InPen and Pendiq)

// The two Bluetooth insulin pens of xDrip+ (`insulin/inpen` and `insulin/pendiq` by JamOrHam, GPL-3.0, see
// THIRD_PARTY_NOTICES.md), ported to CoreBluetooth. Everything but the radio is plain code: the byte formats and
// the two conversations are value types (`InPenSession`, `PendiqSession`) that take what the pen said and answer
// with what to do next, so a scripted pen in the tests can drive them. `BluetoothPenLink` is the only part that
// touches CoreBluetooth. Nothing here has been tried on a real pen.

/// The Bluetooth pens that can be paired.
enum BluetoothPenKind: String, Codable, CaseIterable {
    case inPen
    case pendiq

    var title: String {
        switch self {
        case .inPen: return "InPen"
        case .pendiq: return "Pendiq 2.0"
        }
    }
}

/// Reading and writing the fixed-width fields of the pens' packets. Callers check the length first.
enum BluetoothPenBytes {
    static func u16LE(_ bytes: [UInt8], _ offset: Int) -> Int { Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8) }
    static func u16BE(_ bytes: [UInt8], _ offset: Int) -> Int { (Int(bytes[offset]) << 8) | Int(bytes[offset + 1]) }
    static func i16LE(_ bytes: [UInt8], _ offset: Int) -> Int { Int(Int16(truncatingIfNeeded: u16LE(bytes, offset))) }
    static func i16BE(_ bytes: [UInt8], _ offset: Int) -> Int { Int(Int16(truncatingIfNeeded: u16BE(bytes, offset))) }
    static func u32LE(_ bytes: [UInt8], _ offset: Int) -> Int64 { Int64(u16LE(bytes, offset)) | (Int64(u16LE(bytes, offset + 2)) << 16) }
    static func i32LE(_ bytes: [UInt8], _ offset: Int) -> Int64 { Int64(Int32(truncatingIfNeeded: u32LE(bytes, offset))) }
    static func i32BE(_ bytes: [UInt8], _ offset: Int) -> Int64 {
        Int64(Int32(truncatingIfNeeded: (Int64(u16BE(bytes, offset)) << 16) | Int64(u16BE(bytes, offset + 2))))
    }

    static func littleEndian16(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }

    static func littleEndian32(_ value: Int64) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
         UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)]
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }
}

/// AES-128 in CBC mode without padding, the one call the InPen bonding packet needs.
enum PenAES {
    static func encryptCBC(_ plain: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard !plain.isEmpty, plain.count % kCCBlockSizeAES128 == 0, key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128 else { return nil }
        var output = [UInt8](repeating: 0, count: plain.count + kCCBlockSizeAES128)
        var moved = 0
        let outputCapacity = output.count
        let status: CCCryptorStatus = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                plain.withUnsafeBytes { inputBytes in
                    output.withUnsafeMutableBytes { outputBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES128),
                            CCOptions(0),
                            keyBytes.baseAddress, key.count,
                            ivBytes.baseAddress,
                            inputBytes.baseAddress, plain.count,
                            outputBytes.baseAddress, outputCapacity,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Array(output.prefix(moved))
    }
}

// MARK: InPen

/// How the InPen talks (xDrip+ `InPenService`, `Constants` and the `messages` package).
///
/// The pen is awake only for a few seconds after a dose. The conversation: device information, the pen's
/// authentication flag, (when it is not authenticated: the bonding packet, an AES block keyed from four bytes of
/// the pen's own advertisement, that only matches when the person dialled the priming dose on the pen), then the
/// record index, the pen's clock, the battery, and finally the records themselves as indications.
enum InPenProtocol {
    /// Advertised by the pen, what xDrip+ filters its scan on.
    static let advertisedService = CBUUID(string: "BFD0")
    static let battery = CBUUID(string: "C8A1BFDD-BC3F-493C-AF8D-AE9824F583C6")
    static let attachTime = CBUUID(string: "C8A1BFD2-BC3F-493C-AF8D-AE9824F583C6")
    static let penTime = CBUUID(string: "C8A1BFD4-BC3F-493C-AF8D-AE9824F583C6")
    static let authentication = CBUUID(string: "C8A1BFE3-BC3F-493C-AF8D-AE9824F583C6")
    static let keepAlive = CBUUID(string: "C8A1BFDF-BC3F-493C-AF8D-AE9824F583C6")
    static let bondControl = CBUUID(string: "C8A1BFDB-BC3F-493C-AF8D-AE9824F583C6")
    static let recordIndex = CBUUID(string: "C8A1BFDE-BC3F-493C-AF8D-AE9824F583C6")
    static let remainingIndex = CBUUID(string: "C8A1BFE0-BC3F-493C-AF8D-AE9824F583C6")
    static let recordRequest = CBUUID(string: "C8A1BFDA-BC3F-493C-AF8D-AE9824F583C6")
    static let recordStart = CBUUID(string: "C8A1BFE1-BC3F-493C-AF8D-AE9824F583C6")
    static let recordEnd = CBUUID(string: "C8A1BFE2-BC3F-493C-AF8D-AE9824F583C6")
    static let recordIndicate = CBUUID(string: "C8A1BFD1-BC3F-493C-AF8D-AE9824F583C6")

    /// Device Information characteristics, in xDrip+'s order (model, firmware, hardware, software,
    /// manufacturer, regulatory id, PnP id, serial, system id).
    static let deviceInformation: [CBUUID] = ["2A24", "2A26", "2A27", "2A28", "2A29", "2A2A", "2A50", "2A25", "2A23"].map { CBUUID(string: $0) }

    /// xDrip+ `BaseTx.HEADER_MAGIC`.
    static let challengeMagic: UInt64 = 2_299_122_346_905_637_072
    /// xDrip+ `Constants.COUNTER_ID`; the challenge carries its negative.
    static let counterID: Int32 = 195_850_905
    /// xDrip+ `Constants.MULTIPLIER`: the bonding packet carries the priming dose in half units.
    static let bondMultiplier: Float = 2
    static let keepAliveOpcode: UInt8 = 0xF1
    static let recordRequestOpcode: UInt8 = 0xC7
    /// xDrip+ `InPenService.MAX_BACKLOG`.
    static let maximumBacklog = 80
    /// More records than this and xDrip+ sends a keep-alive before asking for them.
    static let keepAliveRecordThreshold = 30
    /// xDrip+ `TimeRx`: a pen epoch before May 2016 is no clock.
    static let firstValidEpochMillis: Int64 = 1_462_628_838_000
    static let recordSize = 16

    /// xDrip+ `SkeletonCRC16.crc16Msb(bytes, 0xFFFF, 0x8005, length)`.
    static func crc16(_ data: [UInt8], length: Int) -> Int {
        var crc = 0xFFFF
        for index in 0..<min(max(length, 0), data.count) {
            crc ^= Int(data[index]) << 8
            for _ in 0..<8 {
                crc = (crc & 0x8000) != 0 ? (((crc << 1) & 0xFFFF) ^ 0x8005) : ((crc << 1) & 0xFFFF)
            }
        }
        return crc
    }

    /// xDrip+ `ChalTx`: 16 bytes from the advertisement's flag bytes (only bytes 1...3 are used).
    static func challenge(flagBytes: [UInt8]) -> [UInt8]? {
        guard flagBytes.count == 4 else { return nil }
        var bytes: [UInt8] = []
        for shift in stride(from: 0, to: 64, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: challengeMagic >> UInt64(shift)))
        }
        let counter = UInt32(bitPattern: -counterID)
        for shift in stride(from: 0, to: 32, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: counter >> UInt32(shift)))
        }
        bytes += [0x99, flagBytes[3], flagBytes[2], flagBytes[1]]
        return bytes
    }

    /// xDrip+ `BaseTx.format`: the first 13 bytes are xored with the complement of their position.
    static func formatted(_ challenge: [UInt8]) -> [UInt8] {
        challenge.enumerated().map { position, byte in
            position < 0x0D ? byte ^ UInt8(truncatingIfNeeded: ~position) : byte
        }
    }

    /// xDrip+ `BondTx`: AES/CBC/NoPadding with the formatted challenge as key and the 16 random bytes as IV,
    /// over the random bytes xored with the priming dose in half units. The random bytes cancel (CBC xors the
    /// plaintext with the IV again), so the packet is the same for any of them: one AES block of the dose byte.
    static func bondPacket(units: Double, flagBytes: [UInt8], random: [UInt8]) -> [UInt8]? {
        guard random.count == 16, let challenge = challenge(flagBytes: flagBytes) else { return nil }
        let rounded = Float((units * 10).rounded() / 10)
        let dose = UInt8(truncatingIfNeeded: Int(rounded * bondMultiplier))
        let plain = random.map { $0 ^ dose }
        return PenAES.encryptCBC(plain, key: formatted(challenge), iv: random)
    }
}

/// The pen's clock (xDrip+ `TimeRx`): seconds the pen has counted, from which the moment it started follows.
struct InPenPenTime: Equatable {
    let penSeconds: Int64
    /// When the pen's counter was zero, as milliseconds since 1970.
    let epochMillis: Int64

    /// Four bytes, little endian. Nil for another length or an epoch before May 2016.
    static func parse(_ bytes: [UInt8], sampleMillis: Int64) -> InPenPenTime? {
        guard bytes.count == 4 else { return nil }
        let seconds = BluetoothPenBytes.u32LE(bytes, 0)
        let epoch = sampleMillis - seconds * 1000
        guard epoch >= InPenProtocol.firstValidEpochMillis else { return nil }
        return InPenPenTime(penSeconds: seconds, epochMillis: epoch)
    }

    func millis(forPenClockMillis clock: Int64) -> Int64 { epochMillis + clock }
}

/// One 16-byte record of the pen's log (xDrip+ `RecordRx`). Big endian, which is what Java's default
/// `ByteBuffer` gives and what xDrip+ reads: index 2, flags 1, seconds 4, half units 2 (negative: rewind),
/// temperature 1, battery 1, twentieths of a second 1, duration in 50 ms 2, CRC-16 2.
struct InPenRecord: Equatable {
    let index: Int
    let flags: Int
    /// The pen's own clock at the dose, in milliseconds.
    let penClockMillis: Int64
    /// Negative for a rewind (a cartridge change).
    let halfUnits: Int
    let temperature: Int
    let battery: Int
    let durationMillis: Int
    /// xDrip+ computes the checksum but never rejects on it, and so does this port.
    let checksumValid: Bool

    var units: Double { Double(halfUnits) / 2 }
    var isRewind: Bool { halfUnits < 0 }

    static func parse(_ bytes: [UInt8]) -> InPenRecord? {
        guard bytes.count == InPenProtocol.recordSize else { return nil }
        let seconds = BluetoothPenBytes.i32BE(bytes, 3)
        let twentieths = Int64(bytes[11])
        return InPenRecord(index: BluetoothPenBytes.u16BE(bytes, 0),
                           flags: Int(bytes[2]),
                           penClockMillis: seconds * 1000 + twentieths * 50,
                           halfUnits: BluetoothPenBytes.i16BE(bytes, 7),
                           temperature: Int(Int8(bitPattern: bytes[9])),
                           battery: Int(Int8(bitPattern: bytes[10])),
                           durationMillis: BluetoothPenBytes.u16BE(bytes, 12) * 50,
                           checksumValid: InPenProtocol.crc16(bytes, length: 14) == BluetoothPenBytes.u16BE(bytes, 14))
    }

    /// The dose, or nil for a rewind, a record without a usable moment, or an amount a pen cannot have given.
    /// The identity of the dose is the record's index, which is the pen's own counter.
    func dose(time: InPenPenTime, nowSeconds: Int64) -> PenDose? {
        guard !isRewind, halfUnits > 0, penClockMillis >= 0 else { return nil }
        let tenths = halfUnits * 5
        guard tenths <= 600 else { return nil }
        let seconds = Int64((Double(time.millis(forPenClockMillis: penClockMillis)) / 1000).rounded(.down))
        guard seconds >= nowSeconds - PenDoseParser.maximumAgeSeconds, seconds <= nowSeconds + 300 else { return nil }
        return PenDose(relativeSeconds: Int64(index), timestampSeconds: seconds, tenths: tenths, flags: flags)
    }
}

/// Which records to ask for (xDrip+ `InPenService.getRecords`).
enum InPenPlan {
    struct Plan: Equatable {
        /// Inclusive range of record indices, nil when the pen has nothing past the cursor.
        var range: ClosedRange<Int>?
        /// The pen counts lower than the cursor: it was reset, so the cursor starts again (a fork addition,
        /// xDrip+ would stop with "first index is greater than last index" for ever).
        var counterReset: Bool
    }

    static func range(cursor: Int64, lastIndex: Int) -> Plan {
        let reset = cursor > Int64(lastIndex)
        let start = reset ? 0 : cursor
        var first = start > 0 ? Int(start) + 1 : 1
        guard first <= lastIndex else { return Plan(range: nil, counterReset: reset) }
        if lastIndex - first > InPenProtocol.maximumBacklog { first = lastIndex - InPenProtocol.maximumBacklog }
        return Plan(range: first...lastIndex, counterReset: reset)
    }
}

/// What the pen's advertisement gives the pairing. Android hands xDrip+ the raw scan record and the bonding key
/// comes from its bytes 11...13. CoreBluetooth hands over a dictionary instead, so the record is rebuilt in the
/// order the standard puts the fields (flags, service list, manufacturer data, service data, name, power): where
/// the bytes land is a guess until a real pen's advertisement has been compared, which is why the advertisement
/// is kept in the trace.
enum InPenAdvertisement {
    static func reconstructedRecord(_ advertisement: [String: Any]) -> [UInt8] {
        var record: [UInt8] = [0x02, 0x01, 0x06]
        let services = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let short = services.filter { $0.data.count == 2 }
        if !short.isEmpty {
            record.append(UInt8(1 + 2 * short.count))
            record.append(0x03)
            for uuid in short { record.append(contentsOf: Array(uuid.data.reversed())) }
        }
        let long = services.filter { $0.data.count == 16 }
        if !long.isEmpty {
            record.append(UInt8(1 + 16 * long.count))
            record.append(0x07)
            for uuid in long { record.append(contentsOf: Array(uuid.data.reversed())) }
        }
        if let manufacturer = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data {
            record.append(UInt8(truncatingIfNeeded: 1 + manufacturer.count))
            record.append(0xFF)
            record.append(contentsOf: manufacturer)
        }
        if let serviceData = advertisement[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            for (uuid, data) in serviceData.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where uuid.data.count == 2 {
                record.append(UInt8(truncatingIfNeeded: 3 + data.count))
                record.append(0x16)
                record.append(contentsOf: Array(uuid.data.reversed()))
                record.append(contentsOf: data)
            }
        }
        if let name = advertisement[CBAdvertisementDataLocalNameKey] as? String {
            let bytes = Array(name.utf8)
            record.append(UInt8(truncatingIfNeeded: 1 + bytes.count))
            record.append(0x09)
            record.append(contentsOf: bytes)
        }
        return record
    }

    /// xDrip+ `AdvertRx`: the four bytes at position 10.
    static func flagBytes(from record: [UInt8]) -> [UInt8]? {
        record.count >= 14 ? Array(record[10..<14]) : nil
    }
}

/// xDrip+ `PrimeDetection`, for one pen: a dose of the priming size that another dose follows within the
/// priming time is an air shot.
struct InPenPrimeSettings: Equatable {
    var detect = false
    /// Also the dose the person dials on the pen to pair it.
    var units = 2.0
    var gapSeconds: Int64 = 120
    /// xDrip+ "ignore orphan primes": a dose of the priming size that nothing follows counts as an air shot.
    var orphanIsPrime = true

    static func current(defaults: UserDefaults = .standard) -> InPenPrimeSettings {
        var settings = InPenPrimeSettings()
        settings.detect = defaults.bool(forKey: BluetoothPenSettings.detectPrimingKey)
        if defaults.object(forKey: BluetoothPenSettings.primeUnitsKey) != nil {
            settings.units = defaults.double(forKey: BluetoothPenSettings.primeUnitsKey)
        }
        if defaults.object(forKey: BluetoothPenSettings.primeMinutesKey) != nil {
            settings.gapSeconds = Int64((defaults.double(forKey: BluetoothPenSettings.primeMinutesKey) * 60).rounded())
        }
        if defaults.object(forKey: BluetoothPenSettings.orphanPrimesKey) != nil {
            settings.orphanIsPrime = defaults.bool(forKey: BluetoothPenSettings.orphanPrimesKey)
        }
        return settings
    }
}

enum InPenPrimeDetection {
    struct Outcome: Equatable {
        /// Every decided dose, oldest first; `priming` marks the air shots.
        var doses: [PenDose]
        /// A dose of the priming size within the priming time of now with nothing after it yet: neither a prime
        /// nor a dose until the time has passed (xDrip+ leaves it out of both lists).
        var held: [PenDose]
    }

    static func classify(_ doses: [PenDose], settings: InPenPrimeSettings, nowSeconds: Int64) -> Outcome {
        func marked(_ dose: PenDose, priming: Bool) -> PenDose {
            var copy = dose
            copy.priming = priming
            return copy
        }
        let sorted = doses.sorted { ($0.timestampSeconds, $0.relativeSeconds) < ($1.timestampSeconds, $1.relativeSeconds) }
        var decided: [PenDose] = []
        var held: [PenDose] = []
        var candidate: PenDose?
        for dose in sorted {
            if let waiting = candidate {
                let gap = dose.timestampSeconds - waiting.timestampSeconds
                if gap > 0 && gap <= settings.gapSeconds {
                    decided.append(marked(waiting, priming: true))
                    decided.append(marked(dose, priming: false))
                    candidate = nil
                    continue
                }
                decided.append(marked(waiting, priming: settings.orphanIsPrime))
                candidate = nil
            }
            if settings.detect && abs(dose.units - settings.units) < 0.005 {
                candidate = dose
            } else {
                decided.append(marked(dose, priming: false))
            }
        }
        if let waiting = candidate {
            if nowSeconds - waiting.timestampSeconds > settings.gapSeconds {
                decided.append(marked(waiting, priming: settings.orphanIsPrime))
            } else {
                held.append(waiting)
            }
        }
        decided.sort { ($0.timestampSeconds, $0.relativeSeconds) < ($1.timestampSeconds, $1.relativeSeconds) }
        return Outcome(doses: decided, held: held)
    }
}

/// What a finished conversation with a pen leaves behind.
struct BluetoothPenRead: Equatable {
    var doses: [PenDose]
    /// Where the next read starts (the pen's own counter: the InPen's record index, the Pendiq's newest time).
    var readCursor: Int64
    var counterReset = false
    /// The pen said everything it had; false when the link dropped half way.
    var complete: Bool
    var battery: Int?
    var remainingUnits: Double?
}


/// Result of a write to a pen's characteristic, as the sessions need it.
enum PenWriteResult: Equatable {
    case ok
    /// The pen answered with ATT error 1 (the InPen does when the bonding packet is wrong).
    case refused
    case failed
}

/// One conversation with an InPen (xDrip+ `InPenService` state sequence). Feed it what the pen says; it answers
/// with the reads, writes and subscriptions to make next. `outcome` is set when it is over.
struct InPenSession {
    enum Command: Equatable {
        case read(CBUUID)
        case write(CBUUID, [UInt8])
        case subscribe(CBUUID)
    }

    enum Outcome: Equatable {
        /// Every record asked for arrived, or the pen had nothing new.
        case completed
        /// The link stopped after some of the records.
        case partial
        /// The pen is not authenticated and no bonding was possible or it did not take.
        case notAuthenticated
        /// The pen refused the bonding packet: the wrong dose was dialled, or the key is wrong.
        case bondRefused
        case failed
    }

    struct Summary: Equatable {
        var doses: [PenDose]
        var readCursor: Int64
        var counterReset: Bool
        var battery: Int?
        var penIndex: Int?
        var rewinds: Int
    }

    private enum Stage: Equatable {
        case identity, attachTime, authentication, keepAlive, bondControl, authenticationAfterBond
        case recordIndex, remainingIndex, penTime, battery
        case keepAliveBeforeRecords, subscribe, recordStart, recordEnd, recordRequest, receiving, finished
    }

    let cursor: Int64
    let flagBytes: [UInt8]?
    let bondUnits: Double
    private let available: Set<CBUUID>
    private let randomBytes: () -> [UInt8]
    private var stage = Stage.identity
    private var infoQueue: [CBUUID] = []
    private(set) var info: [CBUUID: [UInt8]] = [:]
    private(set) var attachPenSeconds: Int64?
    private(set) var penTime: InPenPenTime?
    private(set) var penIndex: Int?
    private(set) var battery: Int?
    private(set) var needsAuthentication = false
    private(set) var counterReset = false
    private(set) var wanted: ClosedRange<Int>?
    private(set) var records: [Int: InPenRecord] = [:]
    private(set) var outcome: Outcome?

    /// - parameter characteristics: every characteristic the pen's services offer.
    /// - parameter flagBytes: bytes 10...13 of the pen's advertisement, for the bonding packet.
    /// - parameter cursor: the newest record index already read.
    init(characteristics: Set<CBUUID>, cursor: Int64, flagBytes: [UInt8]?, bondUnits: Double,
         random: @escaping () -> [UInt8] = { (0..<16).map { _ in UInt8.random(in: 0...255) } }) {
        self.available = characteristics
        self.cursor = cursor
        self.flagBytes = flagBytes
        self.bondUnits = bondUnits
        self.randomBytes = random
    }

    var isFinished: Bool { outcome != nil }

    /// A step that is over once the pen's reply to it arrives.
    var isReceivingRecords: Bool { stage == .receiving || stage == .recordRequest }

    mutating func start() -> [Command] {
        infoQueue = InPenProtocol.deviceInformation.filter { available.contains($0) }
        return enter(.identity)
    }

    private mutating func finish(_ result: Outcome) -> [Command] {
        outcome = result
        stage = .finished
        return []
    }

    private mutating func enter(_ next: Stage) -> [Command] {
        stage = next
        switch next {
        case .identity:
            if let uuid = infoQueue.first { return [.read(uuid)] }
            return enter(.attachTime)
        case .attachTime:
            if available.contains(InPenProtocol.attachTime) { return [.read(InPenProtocol.attachTime)] }
            return enter(.authentication)
        case .authentication, .authenticationAfterBond:
            return [.read(InPenProtocol.authentication)]
        case .keepAlive, .keepAliveBeforeRecords:
            return [.write(InPenProtocol.keepAlive, [InPenProtocol.keepAliveOpcode])]
        case .bondControl:
            guard let flagBytes, let packet = InPenProtocol.bondPacket(units: bondUnits, flagBytes: flagBytes, random: randomBytes()) else {
                return finish(.notAuthenticated)
            }
            return [.write(InPenProtocol.bondControl, packet)]
        case .recordIndex:
            return [.read(InPenProtocol.recordIndex)]
        case .remainingIndex:
            return [.read(InPenProtocol.remainingIndex)]
        case .penTime:
            return [.read(InPenProtocol.penTime)]
        case .battery:
            return [.read(InPenProtocol.battery)]
        case .subscribe:
            return [.subscribe(InPenProtocol.recordIndicate)]
        case .recordStart:
            guard let wanted else { return finish(.failed) }
            return [.write(InPenProtocol.recordStart, BluetoothPenBytes.littleEndian16(wanted.lowerBound))]
        case .recordEnd:
            guard let wanted else { return finish(.failed) }
            return [.write(InPenProtocol.recordEnd, BluetoothPenBytes.littleEndian16(wanted.upperBound))]
        case .recordRequest:
            return [.write(InPenProtocol.recordRequest, [InPenProtocol.recordRequestOpcode])]
        case .receiving, .finished:
            return []
        }
    }

    /// A characteristic was read; `value` is nil when the read failed or the characteristic is not there.
    mutating func didRead(_ uuid: CBUUID, value: [UInt8]?, nowMillis: Int64) -> [Command] {
        guard outcome == nil else { return [] }
        switch stage {
        case .identity:
            guard uuid == infoQueue.first else { return [] }
            infoQueue.removeFirst()
            if let value { info[uuid] = value }
            return enter(.identity)
        case .attachTime:
            guard uuid == InPenProtocol.attachTime else { return [] }
            if let value, value.count == 4 { attachPenSeconds = BluetoothPenBytes.u32LE(value, 0) }
            return enter(.authentication)
        case .authentication, .authenticationAfterBond:
            guard uuid == InPenProtocol.authentication else { return [] }
            guard let value else { return finish(.failed) }
            if value.first == 0 {
                // After the bonding packet the pen still counts as one that needed it.
                if stage == .authentication { needsAuthentication = false }
                return enter(.recordIndex)
            }
            if stage == .authentication {
                needsAuthentication = true
                return enter(.keepAlive)
            }
            return finish(.notAuthenticated)
        case .recordIndex:
            guard uuid == InPenProtocol.recordIndex else { return [] }
            guard let value, value.count == 1 || value.count == 2 else { return finish(.failed) }
            penIndex = value.count == 1 ? Int(value[0]) : BluetoothPenBytes.u16LE(value, 0)
            return enter(.remainingIndex)
        case .remainingIndex:
            guard uuid == InPenProtocol.remainingIndex else { return [] }
            return enter(.penTime)
        case .penTime:
            guard uuid == InPenProtocol.penTime else { return [] }
            guard let value, let parsed = InPenPenTime.parse(value, sampleMillis: nowMillis) else { return finish(.failed) }
            penTime = parsed
            return enter(.battery)
        case .battery:
            guard uuid == InPenProtocol.battery else { return [] }
            if let value, value.count == 1 { battery = Int(Int8(bitPattern: value[0])) }
            return planRecords()
        default:
            return []
        }
    }

    private mutating func planRecords() -> [Command] {
        guard let penIndex else { return finish(.failed) }
        let plan = InPenPlan.range(cursor: cursor, lastIndex: penIndex)
        counterReset = plan.counterReset
        guard let range = plan.range else { return finish(.completed) }
        wanted = range
        return enter(range.upperBound - range.lowerBound > InPenProtocol.keepAliveRecordThreshold ? .keepAliveBeforeRecords : .subscribe)
    }

    mutating func didWrite(_ uuid: CBUUID, _ result: PenWriteResult) -> [Command] {
        guard outcome == nil else { return [] }
        switch stage {
        case .keepAlive:
            guard uuid == InPenProtocol.keepAlive else { return [] }
            // xDrip+ only logs a failed keep-alive; the bonding packet is what decides.
            return enter(.bondControl)
        case .bondControl:
            guard uuid == InPenProtocol.bondControl else { return [] }
            switch result {
            case .ok: return enter(.authenticationAfterBond)
            case .refused: return finish(.bondRefused)
            case .failed: return finish(.failed)
            }
        case .keepAliveBeforeRecords:
            guard uuid == InPenProtocol.keepAlive else { return [] }
            return enter(.subscribe)
        case .recordStart:
            guard uuid == InPenProtocol.recordStart else { return [] }
            return result == .ok ? enter(.recordEnd) : finish(.failed)
        case .recordEnd:
            guard uuid == InPenProtocol.recordEnd else { return [] }
            return result == .ok ? enter(.recordRequest) : finish(.failed)
        case .recordRequest:
            guard uuid == InPenProtocol.recordRequest else { return [] }
            return result == .ok ? enter(.receiving) : finish(.failed)
        default:
            return []
        }
    }

    mutating func didSubscribe(_ uuid: CBUUID, ok: Bool) -> [Command] {
        guard outcome == nil, stage == .subscribe, uuid == InPenProtocol.recordIndicate else { return [] }
        return ok ? enter(.recordStart) : finish(.failed)
    }

    /// A record arrived as an indication. It can come before the answer to the request write that started it.
    mutating func didNotify(_ uuid: CBUUID, value: [UInt8]) -> [Command] {
        guard outcome == nil, uuid == InPenProtocol.recordIndicate, isReceivingRecords else { return [] }
        if let record = InPenRecord.parse(value) { records[record.index] = record }
        if let wanted, wanted.allSatisfy({ records[$0] != nil }) { return finish(.completed) }
        return []
    }

    /// The link dropped or nothing came for too long.
    mutating func ended() -> [Command] {
        guard outcome == nil else { return [] }
        return finish(isReceivingRecords && !records.isEmpty ? .partial : .failed)
    }

    func summary(nowSeconds: Int64) -> Summary {
        var newCursor = counterReset ? Int64(0) : cursor
        if let wanted {
            var next = wanted.lowerBound
            while next <= wanted.upperBound, records[next] != nil { next += 1 }
            if next > wanted.lowerBound { newCursor = Int64(next - 1) }
        }
        var doses: [PenDose] = []
        if let penTime {
            doses = records.values.sorted { $0.index < $1.index }.compactMap { $0.dose(time: penTime, nowSeconds: nowSeconds) }
        }
        return Summary(doses: doses, readCursor: newCursor, counterReset: counterReset, battery: battery, penIndex: penIndex,
                      rewinds: records.values.filter(\.isRewind).count)
    }
}

// MARK: Pendiq

/// How the Pendiq 2.0 talks (xDrip+ `PendiqService`, `Const`, `PacketStream` and the `messages` package): one
/// write characteristic and one that notifies, commands framed as `02 length counter 01 payload crc16 03`, with
/// the bytes 2...6 escaped and everything cut into 20-byte pieces, each wrapped in its own `02 ... 05|04 03`.
enum PendiqProtocol {
    /// xDrip+ writes the first group as `783b03e`, which Java reads as `0783b03e`.
    static let service = CBUUID(string: "0783B03E-8535-B5A0-7140-A304D2495CB7")
    static let outgoing = CBUUID(string: "0783B03E-8535-B5A0-7140-A304D2495CBA")
    static let incoming = CBUUID(string: "0783B03E-8535-B5A0-7140-A304D2495CB8")

    static let startOfMessage: UInt8 = 0x02
    static let endOfMessage: UInt8 = 0x03
    static let lastFragment: UInt8 = 0x04
    static let moreToFollow: UInt8 = 0x05
    static let escapeCharacter: UInt8 = 0x06
    static let controlShift: UInt8 = 5

    static let commandPacket: UInt8 = 0x01
    static let progressPacket: UInt8 = 0x02
    static let reportPacket: UInt8 = 0x03
    static let resultPacket: UInt8 = 0x04
    static let statusClassifier: UInt8 = 0x01
    static let insulinClassifier: UInt8 = 0x04
    static let ok: UInt8 = 0x01
    static let notOK: UInt8 = 0x02
    static let requestResult: UInt8 = 1
    static let dontRequestResult: UInt8 = 2

    static let opcodeSetInject: UInt8 = 5
    static let opcodeSetTimeAlternative: UInt8 = 14
    static let opcodeGetStatus: UInt8 = 12
    static let opcodeGetInsulinLog: UInt8 = 15

    static let minimumDose = 0.5
    /// xDrip+ `PendiqService.MINIMUM_RSSI`: quieter pens are ignored while scanning.
    static let minimumRSSI = -80
    /// A write must be answered within this many seconds, up to `maximumRetries` times.
    static let replyTimeoutSeconds: TimeInterval = 3
    static let maximumRetries = 3
    /// xDrip+ only takes doses of the last two days.
    static let historyWindowSeconds: Int64 = 2 * 24 * 60 * 60
    static let maximumLogRequests = 100
    private static let mtu = 20
    private static let segment = mtu - 3

    /// xDrip+ `Pendiq.isPendiqName`: "pendiq2" in any case, or eight capital hex digits.
    static func isPendiqName(_ name: String?) -> Bool {
        guard let name else { return false }
        if name.lowercased() == "pendiq2" { return true }
        return name.utf8.count == 8 && name.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x46) }
    }

    /// xDrip+ `CRC16ccitt.crc16ccitt`: polynomial 0x1021, start 0, most significant bit first, two bytes little endian.
    static func crc16CCITT(_ bytes: [UInt8], skipLast: Int, skipFirst: Bool) -> [UInt8] {
        var crc = 0
        var skipping = skipFirst
        for index in 0..<max(0, bytes.count - skipLast) {
            if skipping {
                skipping = false
                continue
            }
            let byte = Int(bytes[index])
            for bit in 0..<8 {
                let input = ((byte >> (7 - bit)) & 1) == 1
                let top = ((crc >> 15) & 1) == 1
                crc = (crc << 1) & 0xFFFF
                if top != input { crc ^= 0x1021 }
            }
        }
        return [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]
    }

    /// xDrip+ `BaseMessage`: start, length without the framing, counter, command packet, payload, CRC, end.
    static func message(counter: Int16, payload: [UInt8]) -> [UInt8] {
        let total = payload.count + 8 + 3
        var data: [UInt8] = [startOfMessage]
        data += BluetoothPenBytes.littleEndian32(Int64(total - 2))
        data += BluetoothPenBytes.littleEndian16(Int(counter))
        data.append(commandPacket)
        data += payload
        data += crc16CCITT(data + [0, 0, 0], skipLast: 3, skipFirst: true)
        data.append(endOfMessage)
        return data
    }

    /// xDrip+ `Pendiq`'s `% 9999`: the sequence number sent for the n-th message.
    static func sequence(forCounter counter: Int) -> Int16 {
        Int16(truncatingIfNeeded: counter % 9999)
    }

    static func statusRequest(counter: Int16) -> [UInt8] {
        message(counter: counter, payload: [requestResult, opcodeGetStatus])
    }

    /// The pen ignores the time argument and answers with its next record, newest first.
    static func insulinLogRequest(counter: Int16) -> [UInt8] {
        message(counter: counter, payload: [requestResult, opcodeGetInsulinLog, 0, 0, 0, 0])
    }

    /// Dials a dose on the pen (xDrip+ "dose prep"): units in hundredths.
    static func setInject(counter: Int16, units: Double) -> [UInt8] {
        var payload: [UInt8] = [dontRequestResult, opcodeSetInject, 0]
        payload += BluetoothPenBytes.littleEndian16(Int(units * 100))
        return message(counter: counter, payload: payload)
    }

    /// Sets the pen's clock to the phone's local standard time (xDrip+ adds the zone's raw offset, not the
    /// daylight saving offset) and passes one byte that says whether the zone observes daylight saving.
    static func setTime(counter: Int16, nowSeconds: Int64, timeZone: TimeZone, at date: Date) -> [UInt8] {
        var payload: [UInt8] = [dontRequestResult, opcodeSetTimeAlternative]
        payload += BluetoothPenBytes.littleEndian32(nowSeconds + Int64(rawOffsetSeconds(timeZone, at: date)))
        payload.append(timeZone.nextDaylightSavingTimeTransition(after: date) != nil ? 1 : 0)
        return message(counter: counter, payload: payload)
    }

    /// Java's `TimeZone.getRawOffset()`: the offset without daylight saving.
    static func rawOffsetSeconds(_ timeZone: TimeZone, at date: Date) -> Int {
        timeZone.secondsFromGMT(for: date) - Int(timeZone.daylightSavingTimeOffset(for: date))
    }

    /// Bytes 2...6 inside the message become `06` and the byte plus five (xDrip+ `escapeControlCharacters`).
    static func escape(_ source: [UInt8]) -> [UInt8] {
        guard source.count >= 2 else { return source }
        var output: [UInt8] = [source[0]]
        for byte in source[1..<(source.count - 1)] {
            if byte > 1 && byte < 7 {
                output.append(escapeCharacter)
                output.append(byte &+ controlShift)
            } else {
                output.append(byte)
            }
        }
        output.append(source[source.count - 1])
        return output
    }

    /// Nil when an escape character ends the data.
    static func unescape(_ source: [UInt8]) -> [UInt8]? {
        var output: [UInt8] = []
        var index = 0
        while index < source.count {
            if source[index] == escapeCharacter {
                index += 1
                guard index < source.count else { return nil }
                output.append(source[index] &- controlShift)
            } else {
                output.append(source[index])
            }
            index += 1
        }
        return output
    }

    /// The pieces to write: the escaped message without its own start and end, 17 bytes at a time, each between a
    /// start and a type byte (`05` more to follow, `04` last) and an end.
    static func fragments(of message: [UInt8]) -> [[UInt8]] {
        let escaped = escape(message)
        guard escaped.count >= 2 else { return [] }
        let wholePieces = (escaped.count - 2) / segment
        let lastBytes = (escaped.count - 2) % segment
        var pieces: [[UInt8]] = []
        var index = 1
        if wholePieces > 0 {
            for number in 1...wholePieces {
                var piece: [UInt8] = [startOfMessage]
                piece += escaped[index..<(index + segment)]
                piece.append(lastBytes == 0 && number == wholePieces ? lastFragment : moreToFollow)
                piece.append(endOfMessage)
                pieces.append(piece)
                index += segment
            }
        }
        if lastBytes != 0 {
            var piece: [UInt8] = [startOfMessage]
            piece += escaped[index..<(index + lastBytes)]
            piece.append(lastFragment)
            piece.append(endOfMessage)
            pieces.append(piece)
        }
        return pieces
    }

    /// xDrip+ `BaseMessage.checkPureCrc`: the CRC over everything but its own two bytes, start 0.
    static func hasValidCRC(_ packet: [UInt8]) -> Bool {
        guard packet.count >= 3 else { return false }
        let checksum = crc16CCITT(packet, skipLast: 2, skipFirst: false)
        return checksum[0] == packet[packet.count - 2] && checksum[1] == packet[packet.count - 1]
    }
}

/// Reassembles the pen's notifications into whole packets (xDrip+ `PacketStream`): bytes before a start are
/// dropped, a fragment ends at `03` with its type byte before it, `04` closes the message and `05` continues
/// it. A message whose length field or CRC does not fit is dropped.
struct PendiqPacketStream {
    private var fragment: [UInt8]?
    private var message: [UInt8] = []

    /// The complete, checked packets (unescaped, with the length field first and the CRC last) this burst finished.
    mutating func add(_ bytes: [UInt8]) -> [[UInt8]] {
        var packets: [[UInt8]] = []
        for byte in bytes {
            if byte == PendiqProtocol.startOfMessage {
                fragment = []
            } else if var current = fragment {
                if byte == PendiqProtocol.endOfMessage {
                    fragment = nil
                    guard let type = current.last else { continue }
                    message += current.dropLast()
                    if type == PendiqProtocol.lastFragment {
                        let complete = message
                        message = []
                        if let packet = PendiqProtocol.unescape(complete), packet.count >= 4,
                           Int(BluetoothPenBytes.i32LE(packet, 0)) == packet.count, PendiqProtocol.hasValidCRC(packet) {
                            packets.append(packet)
                        }
                    } else if type != PendiqProtocol.moreToFollow {
                        message = []
                    }
                } else {
                    current.append(byte)
                    fragment = current
                }
            }
        }
        return packets
    }
}

/// The pen's status answer (xDrip+ `StatusRx`).
struct PendiqStatus: Equatable {
    let pin: String
    let lastDoseSeconds: Int64
    let lastAmount: Double
    let lastAdjustment: Double
    let cartridgeType: Int
    let remainingUnits: Double
    let insulinType: Int

    static let minimumLength = 35

    static func parse(_ packet: [UInt8]) -> PendiqStatus? {
        guard packet.count >= minimumLength else { return nil }
        return PendiqStatus(pin: String(bytes: packet[11..<15], encoding: .ascii) ?? "",
                            lastDoseSeconds: BluetoothPenBytes.i32LE(packet, 21),
                            lastAmount: Double(BluetoothPenBytes.i16LE(packet, 25)) / 100,
                            lastAdjustment: Double(BluetoothPenBytes.i16LE(packet, 27)) / 100,
                            cartridgeType: Int(packet[29]),
                            remainingUnits: Double(BluetoothPenBytes.i16LE(packet, 30)) / 100,
                            insulinType: Int(packet[32]))
    }
}

/// One record of the pen's insulin log (xDrip+ `InsulinLogRx`).
struct PendiqLogEntry: Equatable {
    let timestampSeconds: Int64
    let insulin: Double
    let adjustment: Double
    let kind: Int

    static let minimumLength = 20

    /// The pen keeps local standard time (see `PendiqProtocol.setTime`), so the zone's raw offset comes off.
    static func parse(_ packet: [UInt8], timeZone: TimeZone, at date: Date) -> PendiqLogEntry? {
        guard packet.count >= minimumLength else { return nil }
        let penSeconds = BluetoothPenBytes.i32LE(packet, 9)
        return PendiqLogEntry(timestampSeconds: penSeconds - Int64(PendiqProtocol.rawOffsetSeconds(timeZone, at: date)),
                              insulin: Double(BluetoothPenBytes.i16LE(packet, 15)) / 100,
                              adjustment: Double(BluetoothPenBytes.i16LE(packet, 17)) / 100,
                              kind: Int(packet[19]))
    }

    /// The identity of the dose is its time: the pen has no counter.
    var dose: PenDose? {
        let tenths = Int((insulin * 10).rounded())
        guard tenths > 0, tenths <= 600 else { return nil }
        return PenDose(relativeSeconds: timestampSeconds, timestampSeconds: timestampSeconds, tenths: tenths, flags: 0)
    }
}

/// What a packet from the pen is (xDrip+ `Pendiq.getErrorCode` and `getPacketType`).
enum PendiqPacket: Equatable {
    case error(Int)
    case progress
    case report
    case status(PendiqStatus)
    /// A log record; nil when the pen said "not OK" (no more records) or the record could not be read.
    case insulinLog(PendiqLogEntry?)
    case unknown

    static func classify(_ packet: [UInt8], timeZone: TimeZone, at date: Date) -> PendiqPacket {
        guard packet.count >= 9 else { return .error(1) }
        let type = packet[6]
        if type == PendiqProtocol.progressPacket, packet[7] == PendiqProtocol.notOK, Int8(bitPattern: packet[8]) > 0 {
            return .error(Int(packet[8]))
        }
        switch type {
        case PendiqProtocol.progressPacket:
            return .progress
        case PendiqProtocol.reportPacket:
            return .report
        case PendiqProtocol.resultPacket:
            switch packet[8] {
            case PendiqProtocol.statusClassifier:
                return PendiqStatus.parse(packet).map { PendiqPacket.status($0) } ?? .unknown
            case PendiqProtocol.insulinClassifier:
                guard packet[7] == PendiqProtocol.ok else { return .insulinLog(nil) }
                return .insulinLog(PendiqLogEntry.parse(packet, timeZone: timeZone, at: date))
            default:
                return .unknown
            }
        default:
            return .unknown
        }
    }
}

/// One conversation with a Pendiq 2.0 (xDrip+ `PendiqService`): status, the PIN check, an optional dose to dial,
/// the pen's clock, then the insulin log one record at a time, newest first, until a record the app already has.
struct PendiqSession {
    enum Command: Equatable {
        case subscribe(CBUUID)
        /// Write these pieces in order. `wakeUp`: the pen has said nothing yet, so xDrip+ writes the request twice,
        /// two seconds apart, the first being the one a sleeping pen overlooks.
        case send(fragments: [[UInt8]], wakeUp: Bool)
    }

    enum Outcome: Equatable {
        case completed
        /// The log was being read when the link stopped, or the pen kept the last records to itself.
        case partial
        /// The PIN in the pen's status is not the one set in the app.
        case pinMismatch
        case failed
    }

    struct Summary: Equatable {
        var doses: [PenDose]
        var readCursor: Int64
        var complete: Bool
        var remainingUnits: Double?
        var dosePrepared: Bool
    }

    private enum Stage: Equatable { case subscribe, status, dosePrep, setTime, history, finished }

    let cursor: Int64
    let pin: String
    let timeZone: TimeZone
    private let nextCounter: () -> Int16
    private var doseToPrepare: Double?
    private var stage = Stage.subscribe
    private var stream = PendiqPacketStream()
    private var build: ((Int16) -> [UInt8])?
    private var retries = 0
    private var heardFromPen = false
    private var logRequests = 0
    private(set) var status: PendiqStatus?
    private(set) var entries: [PendiqLogEntry] = []
    private(set) var dosePrepared = false
    private(set) var outcome: Outcome?

    init(cursor: Int64, pin: String, timeZone: TimeZone, doseToPrepare: Double?, nextCounter: @escaping () -> Int16) {
        self.cursor = cursor
        self.pin = pin
        self.timeZone = timeZone
        self.doseToPrepare = doseToPrepare
        self.nextCounter = nextCounter
    }

    var isFinished: Bool { outcome != nil }

    mutating func start() -> [Command] {
        stage = .subscribe
        return [.subscribe(PendiqProtocol.incoming)]
    }

    mutating func didSubscribe(ok: Bool) -> [Command] {
        guard outcome == nil, stage == .subscribe else { return [] }
        guard ok else { return finish(.failed) }
        stage = .status
        return send(wakeUp: true) { PendiqProtocol.statusRequest(counter: $0) }
    }

    private mutating func finish(_ result: Outcome) -> [Command] {
        outcome = result
        stage = .finished
        build = nil
        return []
    }

    private mutating func send(wakeUp: Bool = false, _ builder: @escaping (Int16) -> [UInt8]) -> [Command] {
        retries = 0
        build = builder
        return [.send(fragments: PendiqProtocol.fragments(of: builder(nextCounter())), wakeUp: wakeUp && !heardFromPen)]
    }

    /// The pen's notifications. Everything a burst completes is handled in order.
    mutating func didReceive(_ bytes: [UInt8], now: Date) -> [Command] {
        guard outcome == nil else { return [] }
        heardFromPen = true
        var commands: [Command] = []
        for packet in stream.add(bytes) where outcome == nil {
            commands += handle(PendiqPacket.classify(packet, timeZone: timeZone, at: now), now: now)
        }
        return commands
    }

    private mutating func handle(_ packet: PendiqPacket, now: Date) -> [Command] {
        let nowSeconds = Int64(now.timeIntervalSince1970)
        switch (stage, packet) {
        case (_, .error):
            // xDrip+ only logs it. The request is sent again with a fresh counter instead (a fork change).
            return retry()
        case (.status, .status(let received)):
            status = received
            guard received.pin == pin else { return finish(.pinMismatch) }
            if let units = doseToPrepare, units > 0 {
                stage = .dosePrep
                doseToPrepare = nil
                return send { PendiqProtocol.setInject(counter: $0, units: units) }
            }
            return enterSetTime(now: now)
        case (.dosePrep, .progress):
            dosePrepared = true
            return enterSetTime(now: now)
        case (.setTime, .progress):
            stage = .history
            return requestLog()
        case (.history, .insulinLog(let entry)):
            guard let entry else { return finish(.completed) }
            if entry.timestampSeconds > nowSeconds || nowSeconds - entry.timestampSeconds >= PendiqProtocol.historyWindowSeconds
                || entry.timestampSeconds <= cursor {
                return finish(.completed)
            }
            if !entries.contains(entry) { entries.append(entry) }
            guard logRequests < PendiqProtocol.maximumLogRequests else { return finish(.partial) }
            return requestLog()
        default:
            // A second answer to the doubled first request, or a live report: nothing to do.
            return []
        }
    }

    private mutating func enterSetTime(now: Date) -> [Command] {
        stage = .setTime
        let seconds = Int64(now.timeIntervalSince1970)
        let zone = timeZone
        return send { PendiqProtocol.setTime(counter: $0, nowSeconds: seconds, timeZone: zone, at: now) }
    }

    private mutating func requestLog() -> [Command] {
        logRequests += 1
        return send { PendiqProtocol.insulinLogRequest(counter: $0) }
    }

    /// No reply came within `PendiqProtocol.replyTimeoutSeconds`.
    mutating func replyTimedOut() -> [Command] {
        guard outcome == nil, stage != .subscribe else { return [] }
        return retry()
    }

    private mutating func retry() -> [Command] {
        guard let build else { return [] }
        retries += 1
        guard retries <= PendiqProtocol.maximumRetries else { return finish(stage == .history && !entries.isEmpty ? .partial : .failed) }
        return [.send(fragments: PendiqProtocol.fragments(of: build(nextCounter())), wakeUp: false)]
    }

    /// The link dropped or nothing came for too long.
    mutating func ended() -> [Command] {
        guard outcome == nil else { return [] }
        return finish(stage == .history && !entries.isEmpty ? .partial : .failed)
    }

    func summary() -> Summary {
        let doses = entries.compactMap(\.dose).sorted { $0.timestampSeconds < $1.timestampSeconds }
        var newCursor = cursor
        // The log is read newest first: only a read that reached a record the app had (or the end) proves the
        // older ones are not missing, so only then does the cursor move to the newest.
        if outcome == .completed, let newest = doses.last { newCursor = max(cursor, newest.relativeSeconds) }
        return Summary(doses: doses, readCursor: newCursor, complete: outcome == .completed,
                      remainingUnits: status?.remainingUnits, dosePrepared: dosePrepared)
    }
}


// MARK: Settings and delivery

/// The settings of the Bluetooth pens (UserDefaults). The InPen names are xDrip+'s preference keys.
enum BluetoothPenSettings {
    /// Doses are added to the treatments as they arrive (xDrip+ always did). Off: they wait for the person's review.
    static let autoAddKey = "bluetoothPenAutoAdd"
    /// Keep a connection to every paired pen pending, so that the phone reads a pen as soon as it wakes.
    static let backgroundKey = "bluetoothPenBackground"
    static let detectPrimingKey = "inpenDetectPriming"
    static let primeUnitsKey = "inpenPrimeUnits"
    static let primeMinutesKey = "inpenPrimeMinutes"
    static let orphanPrimesKey = "inpenOrphanPrimesIgnored"
    static let pendiqPinKey = "pendiqPin"
    static let pendiqCounterKey = "pendiqSequenceCounter"
    static let pendiqDoseUnitsKey = "pendiqDoseUnits"

    static func autoAdd(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoAddKey) as? Bool ?? true
    }

    static func keepConnecting(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: backgroundKey)
    }

    /// xDrip+ `Pendiq.checkPin`: "0000" unless set, and a stored "0" means "0000".
    static func pendiqPin(defaults: UserDefaults = .standard) -> String {
        let stored = defaults.string(forKey: pendiqPinKey) ?? "0000"
        return stored.isEmpty || stored == "0" ? "0000" : stored
    }

    /// The dose the person last chose to dial on a Pendiq; 1 unit until one is chosen.
    static func pendiqDoseUnits(defaults: UserDefaults = .standard) -> Double {
        let stored = defaults.double(forKey: pendiqDoseUnitsKey)
        return stored >= PendiqProtocol.minimumDose ? stored : 1.0
    }

    /// xDrip+ `SequenceCounter`: a counter that goes on for ever, sent modulo 9999.
    static func nextPendiqCounter(defaults: UserDefaults = .standard) -> Int16 {
        let counter = defaults.integer(forKey: pendiqCounterKey) + 1
        defaults.set(counter, forKey: pendiqCounterKey)
        return PendiqProtocol.sequence(forCounter: counter)
    }
}

/// Puts what a conversation with a pen read into the pen's record, and the doses into the treatments.
enum BluetoothPenInbox {
    struct Delivery: Equatable {
        /// Treatments added or confirmed.
        var added = 0
        /// Doses left for the person's review.
        var waiting = 0
    }

    /// The pen's record after a read: the doses join the ones still waiting (each once, by the pen's own
    /// counter), the read cursor moves, and a pen whose counter went back starts over.
    static func apply(_ read: BluetoothPenRead, to pen: InsulinPen, now: Date) -> InsulinPen {
        var updated = pen
        if read.counterReset {
            updated.cursor = 0
            updated.pending = nil
        }
        var byCounter: [Int64: PenDose] = [:]
        let waiting = (updated.pending ?? []) + read.doses
        for dose in waiting where dose.relativeSeconds > updated.cursor {
            byCounter[dose.relativeSeconds] = dose
        }
        updated.pending = byCounter.values.sorted { $0.timestampSeconds < $1.timestampSeconds }
        updated.readCursor = read.readCursor
        updated.lastScanAt = now
        if let battery = read.battery { updated.battery = battery }
        if let remaining = read.remainingUnits { updated.remainingUnits = remaining }
        return updated
    }

    /// The waiting doses that can be offered now: the InPen's air shots are marked, and a dose that may still turn
    /// out to be one is held back.
    static func ready(_ pen: InsulinPen, primeSettings: InPenPrimeSettings, nowSeconds: Int64) -> InPenPrimeDetection.Outcome {
        let waiting = (pen.pending ?? []).filter { $0.relativeSeconds > pen.cursor }
        if pen.kind == .inPen {
            return InPenPrimeDetection.classify(waiting, settings: primeSettings, nowSeconds: nowSeconds)
        }
        let plain = waiting.sorted { $0.timestampSeconds < $1.timestampSeconds }.map { dose -> PenDose in
            var copy = dose
            copy.priming = false
            return copy
        }
        return InPenPrimeDetection.Outcome(doses: plain, held: [])
    }

    /// Stores a read and, when the person left it on, adds the doses at once the way the review would with its
    /// default ticks (air shots and doses already logged stay out, a dose that confirms a hand-written entry moves
    /// that entry to the pen's time).
    @MainActor
    @discardableResult
    static func deliver(_ read: BluetoothPenRead, serial: String, coreDataManager: CoreDataManager?,
                        defaults: UserDefaults = .standard, now: Date = Date()) -> Delivery {
        guard let stored = InsulinPenStore.pen(serial: serial, defaults: defaults) else { return Delivery() }
        let pen = apply(read, to: stored, now: now)
        InsulinPenStore.save(pen, defaults: defaults)
        return process(pen, coreDataManager: coreDataManager, defaults: defaults, now: now)
    }

    @MainActor
    @discardableResult
    static func process(_ pen: InsulinPen, coreDataManager: CoreDataManager?, defaults: UserDefaults = .standard,
                        now: Date = Date()) -> Delivery {
        let nowSeconds = Int64(now.timeIntervalSince1970)
        let offered = ready(pen, primeSettings: .current(defaults: defaults), nowSeconds: nowSeconds)
        let held = offered.held.count
        guard BluetoothPenSettings.autoAdd(defaults: defaults), let coreDataManager, !offered.doses.isEmpty else {
            return Delivery(added: 0, waiting: offered.doses.count + held)
        }
        let outcome = InsulinPenImport.review(doses: offered.doses, pen: pen, fullRead: false, coreDataManager: coreDataManager, defaults: defaults)
        let chosen = outcome.candidates.filter(\.preselected).map(\.dose)
        let confirmed = chosen.compactMap { dose in outcome.merges[dose.relativeSeconds].map { (treatment: $0, dose: dose) } }
        let plain = chosen.filter { outcome.merges[$0.relativeSeconds] == nil }
        guard InsulinPenImport.applyMerges(confirmed, pen: pen, coreDataManager: coreDataManager),
              InsulinPenImport.write(plain, reviewed: offered.doses, pen: pen, coreDataManager: coreDataManager, defaults: defaults, now: now) else {
            return Delivery(added: 0, waiting: offered.doses.count + held)
        }
        return Delivery(added: plain.count + confirmed.count, waiting: held)
    }
}


// MARK: Link

/// Finds, pairs and reads the Bluetooth pens with its own CoreBluetooth central, separate from xDrip's CGM
/// connections (the radio side of xDrip+ `InPenService`, `InPenScanMeister`, `FindNearby` and `PendiqService`).
///
/// A pen is paired from a scan (the person picks it; for an InPen the advertisement is kept for the bonding
/// packet) and read by connecting to the stored peripheral. With "keep connecting" on, a connection to every paired
/// pen stays pending, so iOS finishes it whenever the pen wakes, also with the app in the background (not after the
/// system has ended the app). iOS has no bonding call: the system's own pairing sheet appears when the pen asks for
/// an encrypted link.
@MainActor
final class BluetoothPenLink: NSObject, ObservableObject {
    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
        let kind: BluetoothPenKind
        var rssi: Int
        /// The advertisement as Android's scan record would be (InPen), for the bonding packet.
        var advertisement: [UInt8]
    }

    enum State: Equatable {
        case idle
        case scanning(BluetoothPenKind)
        case connecting(String)
        case reading(String)
        case finished(String, added: Int, waiting: Int)
        case failed(String)
    }

    private enum WireStep {
        case write([UInt8])
        case pause
    }

    /// One conversation in progress.
    private final class Active {
        let serial: String
        let kind: BluetoothPenKind
        let name: String
        let peripheral: CBPeripheral
        var characteristics: [CBUUID: CBCharacteristic] = [:]
        var servicesPending = 0
        var inPen: InPenSession?
        var pendiq: PendiqSession?
        var wire: [WireStep] = []
        var replyToken = 0
        var watchdogToken = 0
        var started = false

        init(serial: String, kind: BluetoothPenKind, name: String, peripheral: CBPeripheral) {
            self.serial = serial
            self.kind = kind
            self.name = name
            self.peripheral = peripheral
        }
    }

    static let shared = BluetoothPenLink()
    static let scanSeconds: TimeInterval = 30
    static let connectTimeout: TimeInterval = 45
    /// Nothing from the pen for this long ends the conversation (the system's pairing sheet may take a while).
    static let idleTimeout: TimeInterval = 40
    /// A pen that was just read is not connected to again for this long: it stays reachable after a dose.
    static let rearmDelay: TimeInterval = 60

    @Published private(set) var found: [Found] = []
    @Published private(set) var state = State.idle

    private var central: CBCentralManager?
    private var pendingAction: (() -> Void)?
    private var active: Active?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var watched: [UUID: CBPeripheral] = [:]
    private var doseRequests: [String: Double] = [:]
    private var attempt = 0
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: "InsulinPens")
    private var coreDataManager: CoreDataManager? { TherapyMetricsManager.shared.configuredCoreDataManager }

    private func note(_ message: String) {
        trace("%{public}@", log: log, category: "InsulinPens", type: .info, message)
    }

    private func withCentral(_ action: @escaping () -> Void) {
        if let central, central.state == .poweredOn {
            action()
        } else {
            pendingAction = action
            if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        }
    }

    private static func nowMillis() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: Scanning and pairing

    func startScan(_ kind: BluetoothPenKind) {
        guard active == nil else { return }
        found = []
        state = .scanning(kind)
        attempt += 1
        let scanAttempt = attempt
        withCentral { [weak self] in
            guard let self else { return }
            let services: [CBUUID]? = kind == .inPen ? [InPenProtocol.advertisedService] : nil
            self.central?.scanForPeripherals(withServices: services, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanSeconds) { [weak self] in
                guard let self, self.attempt == scanAttempt, case .scanning = self.state else { return }
                self.stopScan()
            }
        }
    }

    func stopScan() {
        central?.stopScan()
        if case .scanning = state { state = .idle }
    }

    /// Remembers the pen the person picked and reads it. An InPen that is not yet paired with the phone wants the
    /// priming dose dialled on the pen first.
    func pair(_ item: Found) {
        stopScan()
        let serial = item.kind.rawValue + ":" + item.id.uuidString
        var pen = InsulinPenStore.pen(serial: serial) ?? InsulinPen(serial: serial, insulin: nil, addedAt: Date())
        pen.kind = item.kind
        pen.peripheral = item.id
        pen.name = item.name
        if item.kind == .inPen {
            pen.advertisementFlags = InPenAdvertisement.flagBytes(from: item.advertisement)
            note("InPen advertisement as rebuilt for the pairing key: \(BluetoothPenBytes.hex(item.advertisement))")
        }
        InsulinPenStore.save(pen)
        sync(serial: serial)
    }

    func forget(serial: String) {
        if let pen = InsulinPenStore.pen(serial: serial), let id = pen.peripheral {
            if let peripheral = watched.removeValue(forKey: id) { central?.cancelPeripheralConnection(peripheral) }
            if active?.serial == serial { finishActive(report: false) }
        }
        InsulinPenStore.remove(serial: serial)
    }

    // MARK: Reading

    /// Dials this dose on a Pendiq the next time it is connected (xDrip+ "dose prep"), and connects.
    func prepareDose(serial: String, units: Double) {
        guard units >= PendiqProtocol.minimumDose else { return }
        doseRequests[serial] = units
        sync(serial: serial)
    }

    /// Connects to a paired pen and reads it. The pen must be awake: an InPen for a few seconds after a dose.
    func sync(serial: String) {
        guard active == nil, let pen = InsulinPenStore.pen(serial: serial), let kind = pen.kind, let id = pen.peripheral else { return }
        stopScan()
        state = .connecting(pen.displayName)
        attempt += 1
        let thisAttempt = attempt
        withCentral { [weak self] in
            guard let self, let central = self.central else { return }
            guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first ?? self.discovered[id] else {
                self.state = .failed(ExperimentalTexts.text("blePen.notFound", "The pen was not found. Wake it (deliver a dose) and try again."))
                return
            }
            let item = Active(serial: serial, kind: kind, name: pen.displayName, peripheral: peripheral)
            self.active = item
            peripheral.delegate = self
            central.connect(peripheral)
            self.note("connecting to \(kind.title) \(pen.displayName)")
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectTimeout) { [weak self] in
                guard let self, self.attempt == thisAttempt, let current = self.active, current === item, !item.started else { return }
                self.finishActive(problem: ExperimentalTexts.text("blePen.timeout", "The pen did not answer. It is awake for only a few seconds after a dose: deliver a dose and try again."))
            }
        }
    }

    /// Keeps a connection to every paired pen pending (when the setting is on), so a pen is read when it wakes.
    func armWatch() {
        guard BluetoothPenSettings.keepConnecting() else { return }
        withCentral { [weak self] in
            guard let self, let central = self.central else { return }
            for pen in InsulinPenStore.pens() {
                guard pen.kind != nil, let id = pen.peripheral, self.watched[id] == nil, self.active?.peripheral.identifier != id,
                      let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else { continue }
                peripheral.delegate = self
                self.watched[id] = peripheral
                central.connect(peripheral)
            }
        }
    }

    /// Called when the app comes to the foreground.
    func appBecameActive() {
        // A dose that was held back as a possible air shot may be a dose by now, and doses that waited for a review
        // while the setting was off are added once it is on.
        for pen in InsulinPenStore.pens() where pen.kind != nil && !(pen.pending ?? []).isEmpty {
            BluetoothPenInbox.process(pen, coreDataManager: coreDataManager)
        }
        armWatch()
    }

    private func scheduleRearm() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rearmDelay) { [weak self] in
            self?.armWatch()
        }
    }

    // MARK: Conversation

    private func discoverServices(of item: Active) {
        item.started = true
        state = .reading(item.name)
        item.peripheral.discoverServices(nil)
        armWatchdog()
    }

    private func startSession() {
        guard let item = active, let pen = InsulinPenStore.pen(serial: item.serial) else { return }
        let cursor = pen.readCursor ?? 0
        switch item.kind {
        case .inPen:
            let units = InPenPrimeSettings.current().units
            var session = InPenSession(characteristics: Set(item.characteristics.keys), cursor: cursor,
                                       flagBytes: pen.advertisementFlags, bondUnits: units)
            let commands = session.start()
            item.inPen = session
            runInPen(commands)
        case .pendiq:
            guard item.characteristics[PendiqProtocol.incoming] != nil, item.characteristics[PendiqProtocol.outgoing] != nil else {
                finishActive(problem: ExperimentalTexts.text("blePen.noService", "This is not a supported pen."))
                return
            }
            var session = PendiqSession(cursor: cursor, pin: BluetoothPenSettings.pendiqPin(), timeZone: .current,
                                        doseToPrepare: doseRequests[item.serial],
                                        nextCounter: { BluetoothPenSettings.nextPendiqCounter() })
            let commands = session.start()
            item.pendiq = session
            runPendiq(commands)
        }
    }

    // InPen

    private func mutateInPen(_ body: (inout InPenSession) -> [InPenSession.Command]) -> [InPenSession.Command] {
        guard let item = active, var session = item.inPen else { return [] }
        let commands = body(&session)
        item.inPen = session
        return commands
    }

    private func runInPen(_ commands: [InPenSession.Command]) {
        guard let item = active, item.kind == .inPen else { return }
        var queue = commands
        while !queue.isEmpty {
            let command = queue.removeFirst()
            switch command {
            case .read(let uuid):
                if let characteristic = item.characteristics[uuid] {
                    item.peripheral.readValue(for: characteristic)
                } else {
                    queue += mutateInPen { $0.didRead(uuid, value: nil, nowMillis: Self.nowMillis()) }
                }
            case .write(let uuid, let bytes):
                if let characteristic = item.characteristics[uuid] {
                    if characteristic.properties.contains(.write) {
                        item.peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
                    } else {
                        item.peripheral.writeValue(Data(bytes), for: characteristic, type: .withoutResponse)
                        queue += mutateInPen { $0.didWrite(uuid, .ok) }
                    }
                } else {
                    queue += mutateInPen { $0.didWrite(uuid, .failed) }
                }
            case .subscribe(let uuid):
                if let characteristic = item.characteristics[uuid] {
                    item.peripheral.setNotifyValue(true, for: characteristic)
                } else {
                    queue += mutateInPen { $0.didSubscribe(uuid, ok: false) }
                }
            }
        }
        afterEvent()
    }

    // Pendiq

    private func mutatePendiq(_ body: (inout PendiqSession) -> [PendiqSession.Command]) -> [PendiqSession.Command] {
        guard let item = active, var session = item.pendiq else { return [] }
        let commands = body(&session)
        item.pendiq = session
        return commands
    }

    private func runPendiq(_ commands: [PendiqSession.Command]) {
        guard let item = active, item.kind == .pendiq else { return }
        for command in commands {
            switch command {
            case .subscribe(let uuid):
                if let characteristic = item.characteristics[uuid] {
                    item.peripheral.setNotifyValue(true, for: characteristic)
                } else {
                    runPendiq(mutatePendiq { $0.didSubscribe(ok: false) })
                    return
                }
            case .send(let fragments, let wakeUp):
                var steps = fragments.map { WireStep.write($0) }
                if wakeUp { steps = steps + [WireStep.pause] + steps }
                item.wire = steps
                item.replyToken += 1
                writeNextPendiq()
            }
        }
        afterEvent()
    }

    private func writeNextPendiq() {
        guard let item = active, item.kind == .pendiq else { return }
        guard !item.wire.isEmpty else {
            armReplyTimer()
            return
        }
        let step = item.wire.removeFirst()
        switch step {
        case .pause:
            let token = item.replyToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, let current = self.active, current === item, current.replyToken == token else { return }
                self.writeNextPendiq()
            }
        case .write(let bytes):
            guard let characteristic = item.characteristics[PendiqProtocol.outgoing] else {
                finishActive(problem: ExperimentalTexts.text("blePen.noService", "This is not a supported pen."))
                return
            }
            if characteristic.properties.contains(.write) {
                item.peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
            } else {
                item.peripheral.writeValue(Data(bytes), for: characteristic, type: .withoutResponse)
                let token = item.replyToken
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self, let current = self.active, current === item, current.replyToken == token else { return }
                    self.writeNextPendiq()
                }
            }
        }
    }

    /// xDrip+ `expectReply`: a request nobody answers within three seconds is sent again.
    private func armReplyTimer() {
        guard let item = active else { return }
        item.replyToken += 1
        let token = item.replyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + PendiqProtocol.replyTimeoutSeconds) { [weak self] in
            guard let self, let current = self.active, current === item, current.replyToken == token else { return }
            self.runPendiq(self.mutatePendiq { $0.replyTimedOut() })
        }
    }

    // MARK: Ending

    private func afterEvent() {
        guard let item = active else { return }
        let finished = (item.inPen?.isFinished ?? false) || (item.pendiq?.isFinished ?? false)
        if finished { finishActive() } else { armWatchdog() }
    }

    private func armWatchdog() {
        guard let item = active else { return }
        item.watchdogToken += 1
        let token = item.watchdogToken
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleTimeout) { [weak self] in
            guard let self, let current = self.active, current === item, current.watchdogToken == token else { return }
            self.note("no word from the pen for \(Int(Self.idleTimeout)) s")
            self.endSession()
        }
    }

    /// The link dropped or went quiet: the sessions say what they have.
    private func endSession() {
        guard let item = active else { return }
        switch item.kind {
        case .inPen: _ = mutateInPen { $0.ended() }
        case .pendiq: _ = mutatePendiq { $0.ended() }
        }
        finishActive()
    }

    private func problemText(inPen outcome: InPenSession.Outcome) -> String? {
        let units = String(format: "%.1f", InPenPrimeSettings.current().units)
        switch outcome {
        case .completed, .partial:
            return nil
        case .notAuthenticated:
            return String(format: ExperimentalTexts.text("blePen.notAuthenticated", "The pen is not paired with this phone. Dial %@ units on the pen, press its top to deliver them into the air and look for the pen again."), units)
        case .bondRefused:
            return String(format: ExperimentalTexts.text("blePen.bondRefused", "The pen refused the pairing. Dial exactly %@ units and press the top of the pen, then try again."), units)
        case .failed:
            return ExperimentalTexts.text("blePen.readFailed", "The pen could not be read.")
        }
    }

    private func problemText(pendiq outcome: PendiqSession.Outcome) -> String? {
        switch outcome {
        case .completed, .partial:
            return nil
        case .pinMismatch:
            return ExperimentalTexts.text("blePen.pinMismatch", "The PIN set in the app is not the PIN of the pen.")
        case .failed:
            return ExperimentalTexts.text("blePen.readFailed", "The pen could not be read.")
        }
    }

    /// Hands what was read to the inbox, drops the connection and says how it went.
    private func finishActive(problem: String? = nil, report: Bool = true) {
        guard let item = active else { return }
        active = nil
        attempt += 1
        central?.cancelPeripheralConnection(item.peripheral)
        watched[item.peripheral.identifier] = nil
        let nowSeconds = Int64(Date().timeIntervalSince1970)
        var read: BluetoothPenRead?
        var failure = problem
        switch item.kind {
        case .inPen:
            if let session = item.inPen, let outcome = session.outcome {
                let summary = session.summary(nowSeconds: nowSeconds)
                read = BluetoothPenRead(doses: summary.doses, readCursor: summary.readCursor, counterReset: summary.counterReset,
                                        complete: outcome == .completed, battery: summary.battery, remainingUnits: nil)
                failure = failure ?? problemText(inPen: outcome)
                note("InPen read ended: \(outcome), \(summary.doses.count) doses, index \(summary.penIndex.map(String.init) ?? "-"), cursor \(summary.readCursor)")
            }
        case .pendiq:
            if let session = item.pendiq, let outcome = session.outcome {
                let summary = session.summary()
                read = BluetoothPenRead(doses: summary.doses, readCursor: summary.readCursor, counterReset: false,
                                        complete: summary.complete, battery: nil, remainingUnits: summary.remainingUnits)
                if summary.dosePrepared { doseRequests[item.serial] = nil }
                failure = failure ?? problemText(pendiq: outcome)
                note("Pendiq read ended: \(outcome), \(summary.doses.count) doses, cursor \(summary.readCursor)")
            }
        }
        var delivery = BluetoothPenInbox.Delivery()
        if report, let read, !(read.doses.isEmpty && !read.complete) {
            delivery = BluetoothPenInbox.deliver(read, serial: item.serial, coreDataManager: coreDataManager)
        }
        if report {
            if let failure, delivery.added == 0, delivery.waiting == 0 {
                state = .failed(failure)
            } else {
                state = .finished(item.name, added: delivery.added, waiting: delivery.waiting)
            }
        }
        if BluetoothPenSettings.keepConnecting() { scheduleRearm() }
    }
}

extension BluetoothPenLink: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard central.state == .poweredOn, let action = pendingAction else {
                if central.state == .unauthorized || central.state == .poweredOff {
                    state = .failed(ExperimentalTexts.text("blePen.bluetoothOff", "Bluetooth is off or not allowed for xDrip."))
                }
                return
            }
            pendingAction = nil
            action()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rssi = RSSI.intValue
        let identifier = peripheral.identifier
        MainActor.assumeIsolated {
            guard case .scanning(let kind) = state, rssi != 127, rssi > PendiqProtocol.minimumRSSI || kind == .inPen else { return }
            if kind == .pendiq, !PendiqProtocol.isPendiqName(name) { return }
            discovered[identifier] = peripheral
            let record = kind == .inPen ? InPenAdvertisement.reconstructedRecord(advertisementData) : []
            if let index = found.firstIndex(where: { $0.id == identifier }) {
                found[index].rssi = rssi
                if kind == .inPen { found[index].advertisement = record }
            } else {
                found.append(Found(id: identifier, name: name ?? kind.title, kind: kind, rssi: rssi, advertisement: record))
                note("found \(kind.title) \(name ?? "-") rssi \(rssi)")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            if let item = active, item.peripheral === peripheral {
                discoverServices(of: item)
            } else if active == nil, let pen = InsulinPenStore.pens().first(where: { $0.peripheral == peripheral.identifier }), let kind = pen.kind {
                // A pending connection of the background watch finished: the pen woke.
                let item = Active(serial: pen.serial, kind: kind, name: pen.displayName, peripheral: peripheral)
                active = item
                peripheral.delegate = self
                discoverServices(of: item)
            } else {
                // Another pen is being read; this one is connected to again later.
                central.cancelPeripheralConnection(peripheral)
                watched[peripheral.identifier] = nil
                scheduleRearm()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            watched[peripheral.identifier] = nil
            if let item = active, item.peripheral === peripheral {
                finishActive(problem: error?.localizedDescription ?? ExperimentalTexts.text("blePen.timeout", "The pen did not answer. It is awake for only a few seconds after a dose: deliver a dose and try again."))
            } else if BluetoothPenSettings.keepConnecting() {
                scheduleRearm()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            watched[peripheral.identifier] = nil
            if let item = active, item.peripheral === peripheral {
                note("link to \(item.name) ended")
                endSession()
            } else if BluetoothPenSettings.keepConnecting() {
                scheduleRearm()
            }
        }
    }
}

extension BluetoothPenLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let item = active, item.peripheral === peripheral else { return }
            guard error == nil, let services = peripheral.services, !services.isEmpty else {
                finishActive(problem: ExperimentalTexts.text("blePen.noService", "This is not a supported pen."))
                return
            }
            item.servicesPending = services.count
            for service in services { peripheral.discoverCharacteristics(nil, for: service) }
            armWatchdog()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard let item = active, item.peripheral === peripheral else { return }
            for characteristic in service.characteristics ?? [] where item.characteristics[characteristic.uuid] == nil {
                item.characteristics[characteristic.uuid] = characteristic
            }
            item.servicesPending -= 1
            if item.servicesPending <= 0 { startSession() } else { armWatchdog() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        let succeeded = error == nil && characteristic.isNotifying
        MainActor.assumeIsolated {
            guard let item = active, item.peripheral === peripheral else { return }
            switch item.kind {
            case .inPen: runInPen(mutateInPen { $0.didSubscribe(uuid, ok: succeeded) })
            case .pendiq: runPendiq(mutatePendiq { $0.didSubscribe(ok: succeeded) })
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        let code = (error as NSError?)?.code
        MainActor.assumeIsolated {
            guard let item = active, item.peripheral === peripheral else { return }
            switch item.kind {
            case .inPen:
                let result: PenWriteResult = error == nil ? .ok : (code == 1 ? .refused : .failed)
                runInPen(mutateInPen { $0.didWrite(uuid, result) })
            case .pendiq:
                if error == nil {
                    writeNextPendiq()
                } else {
                    item.wire = []
                    runPendiq(mutatePendiq { $0.replyTimedOut() })
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        let bytes: [UInt8]? = error == nil ? characteristic.value.map { Array($0) } : nil
        MainActor.assumeIsolated {
            guard let item = active, item.peripheral === peripheral else { return }
            switch item.kind {
            case .inPen:
                if uuid == InPenProtocol.recordIndicate {
                    guard let bytes else { return }
                    runInPen(mutateInPen { $0.didNotify(uuid, value: bytes) })
                } else {
                    runInPen(mutateInPen { $0.didRead(uuid, value: bytes, nowMillis: Self.nowMillis()) })
                }
            case .pendiq:
                guard uuid == PendiqProtocol.incoming, let bytes else { return }
                item.replyToken += 1
                runPendiq(mutatePendiq { $0.didReceive(bytes, now: Date()) })
            }
        }
    }
}

// MARK: - Settings

/// The known pens, the NFC scan, the Bluetooth pens and the review of what a read found.
struct InsulinPenSettingsView: View {
    private struct Review: Identifiable {
        let id = UUID()
        var pen: InsulinPen
        let candidates: [InsulinPenImport.Candidate]
        let complete: Bool
        /// The hand-written treatment each confirmed dose would update.
        var merges: [Int64: TreatmentEntry] = [:]
    }

    @ObservedObject private var link = BluetoothPenLink.shared
    @State private var pens = InsulinPenStore.pens()
    @State private var fullRead = false
    @State private var isScanning = false
    @State private var message: String?
    @State private var review: Review?
    @State private var autoAdd = BluetoothPenSettings.autoAdd()
    @State private var keepConnecting = BluetoothPenSettings.keepConnecting()
    @State private var priming = InPenPrimeSettings.current()
    @State private var pendiqPin = BluetoothPenSettings.pendiqPin()
    @State private var pendiqUnits = BluetoothPenSettings.pendiqDoseUnits()
    #if canImport(CoreNFC)
    @State private var scanner = InsulinPenScanner()
    #endif

    /// The insulins a pen can hold, with the pen's own one even when it has been deleted since.
    private func insulinChoices(for pen: InsulinPen) -> [InsulinProfile] {
        let choices = InsulinProfile.perDoseBolusChoices + InsulinProfile.basalChoices
        guard let current = pen.profile, !choices.contains(current) else { return choices }
        return choices + [current]
    }
    private var hasPendiq: Bool { pens.contains { $0.kind == .pendiq } }

    var body: some View {
        List {
            nfcSection
            bluetoothSection
            bluetoothOptionsSection
            if !pens.isEmpty { knownPensSection }
        }
        .navigationTitle(ExperimentalTexts.text("pens", "Insulin pens"))
        .onReceive(link.$state) { _ in pens = InsulinPenStore.pens() }
        .onDisappear { link.stopScan() }
        .sheet(item: $review) { review in
            InsulinPenReviewView(pen: review.pen, candidates: review.candidates, complete: review.complete, merges: review.merges) { imported in
                pens = InsulinPenStore.pens()
                message = String(format: ExperimentalTexts.text("pensImportedNow", "%d doses added to the treatments."), imported)
            }
        }
    }

    // MARK: Sections

    private var nfcSection: some View {
        Section(footer: Text(ExperimentalTexts.text("pensScanFooter", "Hold the top of the iPhone against the pen's dose display until the read finishes; a long log takes several seconds. Only doses newer than the last import are offered, unless the whole log is asked for. The pen has no clock: dose times are worked out from its counter and this phone's clock at the moment of the scan."))) {
            Button {
                Task { await scan() }
            } label: {
                HStack {
                    Label(ExperimentalTexts.text("pensScan", "Scan a pen"), systemImage: "wave.3.right")
                    if isScanning { Spacer(); ProgressView() }
                }
            }
            .disabled(isScanning)
            Toggle(ExperimentalTexts.text("pensFullRead", "Read the whole log next time"), isOn: $fullRead)
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var bluetoothSection: some View {
        Section(header: Text(ExperimentalTexts.text("blePen.header", "Bluetooth pens")),
                footer: Text(ExperimentalTexts.text("blePen.footer", "An InPen is awake for only a few seconds after a dose, so deliver a dose (or dial and deliver the priming dose to pair it) and search straight away. A Pendiq 2.0 is found while it is switched on; its PIN is set below. iOS asks to pair when the pen needs it. A pen that is paired is read when you press Read now, and with the setting below also in the background, as long as the app has not been closed."))) {
            if case .scanning = link.state {
                HStack {
                    ProgressView()
                    Text(ExperimentalTexts.text("blePen.searching", "Searching…"))
                    Spacer()
                    Button(Texts_Common.Cancel) { link.stopScan() }
                }
            } else {
                Button { link.startScan(.inPen) } label: {
                    Label(ExperimentalTexts.text("blePen.findInPen", "Find an InPen"), systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(isBusy)
                Button { link.startScan(.pendiq) } label: {
                    Label(ExperimentalTexts.text("blePen.findPendiq", "Find a Pendiq"), systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(isBusy)
            }
            ForEach(link.found) { item in
                Button {
                    link.pair(item)
                    pens = InsulinPenStore.pens()
                } label: {
                    LabeledContent(item.name, value: item.kind.title + " · " + String(format: "%ld dBm", item.rssi))
                }
            }
            if let status = bluetoothStatus {
                HStack {
                    if isBusy { ProgressView() }
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var bluetoothOptionsSection: some View {
        Section(header: Text(ExperimentalTexts.text("blePen.optionsHeader", "Bluetooth pen options")),
                footer: Text(ExperimentalTexts.text("blePen.optionsFooter", "Add doses automatically puts the doses of every read straight into the treatments (air shots and doses that are already logged stay out, and a dose that confirms an injection you wrote down moves that entry to the pen's time); switched off, they wait for your review. An InPen only pairs when the priming dose below is delivered into the air with its top pressed, and with air shot detection a dose of that size followed by another within the window is not counted as therapy. The Pendiq PIN is the one set on the pen, 0000 unless it was changed."))) {
            Toggle(ExperimentalTexts.text("blePen.autoAdd", "Add doses automatically"), isOn: $autoAdd)
                .onChange(of: autoAdd) { _, value in UserDefaults.standard.set(value, forKey: BluetoothPenSettings.autoAddKey) }
            Toggle(ExperimentalTexts.text("blePen.background", "Keep connecting in the background"), isOn: $keepConnecting)
                .onChange(of: keepConnecting) { _, enabled in
                    UserDefaults.standard.set(enabled, forKey: BluetoothPenSettings.backgroundKey)
                    if enabled { link.armWatch() }
                }
            Toggle(ExperimentalTexts.text("blePen.detectPriming", "Detect air shots (InPen)"), isOn: $priming.detect)
                .onChange(of: priming.detect) { _, value in UserDefaults.standard.set(value, forKey: BluetoothPenSettings.detectPrimingKey) }
            Stepper(value: $priming.units, in: 0.5...5, step: 0.5) {
                Text(String(format: ExperimentalTexts.text("blePen.primeUnits", "Priming dose: %@ units"), unitsText(priming.units)))
            }
            .onChange(of: priming.units) { _, value in UserDefaults.standard.set(value, forKey: BluetoothPenSettings.primeUnitsKey) }
            Stepper(value: primeMinutes, in: 1...10, step: 1) {
                Text(String(format: ExperimentalTexts.text("blePen.primeMinutes", "Air shot window: %ld min"), Int(primeMinutes.wrappedValue)))
            }
            Toggle(ExperimentalTexts.text("blePen.orphanPrimes", "Count a lone priming dose as an air shot"), isOn: $priming.orphanIsPrime)
                .onChange(of: priming.orphanIsPrime) { _, value in UserDefaults.standard.set(value, forKey: BluetoothPenSettings.orphanPrimesKey) }
            HStack {
                Text(ExperimentalTexts.text("blePen.pendiqPin", "Pendiq PIN"))
                Spacer()
                TextField("0000", text: $pendiqPin)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                    .onChange(of: pendiqPin) { _, value in
                        let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                        if digits != value { pendiqPin = digits }
                        UserDefaults.standard.set(digits, forKey: BluetoothPenSettings.pendiqPinKey)
                    }
            }
            if hasPendiq {
                Stepper(value: $pendiqUnits, in: PendiqProtocol.minimumDose...30, step: 0.5) {
                    Text(String(format: ExperimentalTexts.text("blePen.pendiqUnits", "Dose to dial on a Pendiq: %@ units"), unitsText(pendiqUnits)))
                }
                .onChange(of: pendiqUnits) { _, value in UserDefaults.standard.set(value, forKey: BluetoothPenSettings.pendiqDoseUnitsKey) }
            }
        }
    }

    private var knownPensSection: some View {
        Section(header: Text(ExperimentalTexts.text("pensKnown", "Pens")),
                footer: Text(ExperimentalTexts.text("pensKnownFooter", "Choose the insulin in each pen. A pen with a basal or premixed insulin logs basal injections, any other pen boluses. Removing a pen forgets what was imported from it, not the treatments."))) {
            ForEach(pens) { pen in
                VStack(alignment: .leading, spacing: 6) {
                    Picker(pen.displayName, selection: insulinBinding(for: pen)) {
                        Text(ExperimentalTexts.text("notSet", "Not set")).tag(String?.none)
                        ForEach(insulinChoices(for: pen), id: \.self) { profile in
                            Text(profile.displayName).tag(String?.some(profile.rawValue))
                        }
                    }
                    Text(String(format: ExperimentalTexts.text("pensImported", "%d doses imported"), pen.importedCount)
                         + (pen.lastScanAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if let kind = pen.kind {
                        Text(detail(of: pen, kind: kind)).font(.caption).foregroundStyle(.secondary)
                        bluetoothButtons(for: pen, kind: kind)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { pens[$0].serial }.forEach { BluetoothPenLink.shared.forget(serial: $0) }
                pens = InsulinPenStore.pens()
            }
        }
    }

    @ViewBuilder
    private func bluetoothButtons(for pen: InsulinPen, kind: BluetoothPenKind) -> some View {
        let waiting = waitingDoses(of: pen)
        HStack(spacing: 16) {
            Button(ExperimentalTexts.text("blePen.readNow", "Read now")) { link.sync(serial: pen.serial) }
                .disabled(isBusy)
            if waiting > 0 {
                Button(String(format: ExperimentalTexts.text("blePen.reviewWaiting", "Review %ld doses"), waiting)) { openReview(pen) }
            }
            if kind == .pendiq {
                Button(String(format: ExperimentalTexts.text("blePen.dial", "Dial %@ units"), unitsText(pendiqUnits))) {
                    link.prepareDose(serial: pen.serial, units: pendiqUnits)
                }
                .disabled(isBusy)
            }
        }
        .font(.footnote)
        .buttonStyle(.borderless)
    }

    // MARK: Pieces

    private var isBusy: Bool {
        switch link.state {
        case .connecting, .reading: return true
        default: return false
        }
    }

    private var bluetoothStatus: String? {
        switch link.state {
        case .idle, .scanning:
            return nil
        case .connecting(let name):
            return String(format: ExperimentalTexts.text("blePen.connecting", "Connecting to %@…"), name)
        case .reading(let name):
            return String(format: ExperimentalTexts.text("blePen.reading", "Reading %@…"), name)
        case .finished(let name, let added, let waiting):
            return String(format: ExperimentalTexts.text("blePen.finished", "%@: %ld doses added, %ld waiting for your review."), name, added, waiting)
        case .failed(let text):
            return text
        }
    }

    private var primeMinutes: Binding<Double> {
        Binding(get: { (Double(priming.gapSeconds) / 60).rounded() },
                set: { newValue in
                    priming.gapSeconds = Int64((newValue * 60).rounded())
                    UserDefaults.standard.set(newValue, forKey: BluetoothPenSettings.primeMinutesKey)
                })
    }

    private func unitsText(_ units: Double) -> String {
        units == units.rounded() ? String(Int(units)) : String(format: "%.1f", units)
    }

    private func waitingDoses(of pen: InsulinPen) -> Int {
        BluetoothPenInbox.ready(pen, primeSettings: priming, nowSeconds: Int64(Date().timeIntervalSince1970)).doses.count
    }

    private func detail(of pen: InsulinPen, kind: BluetoothPenKind) -> String {
        var parts = [kind.title]
        if let battery = pen.battery { parts.append(String(format: ExperimentalTexts.text("blePen.battery", "battery %ld %%"), battery)) }
        if let remaining = pen.remainingUnits { parts.append(String(format: ExperimentalTexts.text("blePen.remaining", "%@ units left"), unitsText(remaining))) }
        let waiting = waitingDoses(of: pen)
        if waiting > 0 { parts.append(String(format: ExperimentalTexts.text("blePen.waiting", "%ld doses waiting"), waiting)) }
        return parts.joined(separator: " · ")
    }

    private func insulinBinding(for pen: InsulinPen) -> Binding<String?> {
        Binding(get: { InsulinPenStore.pen(serial: pen.serial)?.insulin },
                set: { newValue in
                    guard var stored = InsulinPenStore.pen(serial: pen.serial) else { return }
                    stored.insulin = newValue
                    InsulinPenStore.save(stored)
                    pens = InsulinPenStore.pens()
                })
    }

    /// The doses a Bluetooth pen has read and that are still waiting, for the same review the NFC scan uses.
    private func openReview(_ pen: InsulinPen) {
        guard let stored = InsulinPenStore.pen(serial: pen.serial) else { return }
        let offered = BluetoothPenInbox.ready(stored, primeSettings: .current(), nowSeconds: Int64(Date().timeIntervalSince1970)).doses
        let plan = InsulinPenImport.review(doses: offered, pen: stored, fullRead: false,
                                           coreDataManager: TherapyMetricsManager.shared.configuredCoreDataManager)
        if plan.candidates.isEmpty {
            message = ExperimentalTexts.text("pensNothingNew", "No new doses on this pen.")
        } else {
            review = Review(pen: stored, candidates: plan.candidates, complete: true, merges: plan.merges)
        }
    }

    @MainActor
    private func scan() async {
        message = nil
        #if canImport(CoreNFC)
        isScanning = true
        let wholeLog = fullRead
        let result = await scanner.scan { serial in wholeLog ? 0 : (InsulinPenStore.pen(serial: serial)?.cursor ?? 0) }
        isScanning = false
        switch result {
        case .read(let serial, let doses, let complete):
            var pen = InsulinPenStore.pen(serial: serial) ?? InsulinPen(serial: serial, insulin: nil, addedAt: Date())
            pen.lastScanAt = Date()
            InsulinPenStore.save(pen)
            pens = InsulinPenStore.pens()
            let plan = InsulinPenImport.review(doses: doses, pen: pen, fullRead: wholeLog,
                                               coreDataManager: TherapyMetricsManager.shared.configuredCoreDataManager)
            fullRead = false
            if plan.candidates.isEmpty {
                message = ExperimentalTexts.text("pensNothingNew", "No new doses on this pen.")
            } else {
                review = Review(pen: pen, candidates: plan.candidates, complete: complete, merges: plan.merges)
            }
        case .failed:
            message = ExperimentalTexts.text("pen.readFailed", "The pen could not be read. Try again and hold the phone still.")
        case .unavailable:
            message = ExperimentalTexts.text("pensUnavailable", "NFC is not available on this device.")
        case .cancelled:
            break
        }
        #else
        message = ExperimentalTexts.text("pensUnavailable", "NFC is not available on this device.")
        #endif
    }
}

/// Lets the person tick which scanned doses become treatments.
struct InsulinPenReviewView: View {
    let pen: InsulinPen
    let candidates: [InsulinPenImport.Candidate]
    let complete: Bool
    let merges: [Int64: TreatmentEntry]
    let onImported: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int64>
    @State private var failed = false

    init(pen: InsulinPen, candidates: [InsulinPenImport.Candidate], complete: Bool, merges: [Int64: TreatmentEntry] = [:],
         onImported: @escaping (Int) -> Void) {
        self.pen = pen
        self.candidates = candidates
        self.complete = complete
        self.merges = merges
        self.onImported = onImported
        _selected = State(initialValue: Set(candidates.filter(\.preselected).map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(pen.profile?.displayName ?? pen.serial), footer: Text(footer)) {
                    ForEach(candidates) { candidate in
                        Button {
                            if selected.contains(candidate.id) { selected.remove(candidate.id) } else { selected.insert(candidate.id) }
                        } label: {
                            HStack {
                                Image(systemName: selected.contains(candidate.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ChartCursorCard.units(candidate.dose.units)).foregroundStyle(ConstantsAppColors.rowTitleText)
                                    Text(candidate.dose.date.formatted(date: .abbreviated, time: .shortened) + remark(candidate))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if failed {
                    Text(ExperimentalTexts.text("pensSaveFailed", "The doses could not be saved.")).foregroundStyle(Color.red)
                }
            }
            .navigationTitle(ExperimentalTexts.text("pensReview", "Doses on the pen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Texts_Common.Cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ExperimentalTexts.text("pensImport", "Add")) { add() }
                }
            }
        }
    }

    private var footer: String {
        var text = ExperimentalTexts.text("pensReviewFooter", "Ticked doses are added as treatments. Unticked doses are not offered again unless the whole log is read. A small dose within a minute before another is taken for an air shot and starts unticked, as does a dose that is already in the treatments. A dose that confirms an injection you wrote down yourself (same insulin and amount, at most 15 minutes apart, in the same order) starts ticked: that entry then takes the pen's time instead of the injection being added twice.")
        if pen.profile == nil { text += " " + ExperimentalTexts.text("pensNoInsulin", "No insulin is chosen for this pen, so the doses are added as boluses without a named insulin.") }
        if !complete { text += " " + ExperimentalTexts.text("pensPartial", "The read was cut short: older doses may be missing. Scan again to get them.") }
        return text
    }

    private func remark(_ candidate: InsulinPenImport.Candidate) -> String {
        if let entryDate = candidate.mergesWith {
            return " · " + String(format: ExperimentalTexts.text("pensConfirmsEntry", "confirms your entry at %@"),
                                  entryDate.formatted(date: .omitted, time: .shortened))
        }
        if candidate.dose.priming { return " · " + ExperimentalTexts.text("pensPriming", "air shot?") }
        if candidate.alreadyLogged { return " · " + ExperimentalTexts.text("pensAlreadyLogged", "already logged") }
        if candidate.dose.flags != 0 { return " · " + ExperimentalTexts.text("pensFlagged", "flagged by the pen") }
        return ""
    }

    private func add() {
        guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else { failed = true; return }
        let chosen = candidates.map(\.dose).filter { selected.contains($0.id) }
        // A ticked dose that confirms a hand-written entry moves that entry to the pen's time
        // instead of adding the injection a second time.
        let confirmed = chosen.compactMap { dose in merges[dose.relativeSeconds].map { (treatment: $0, dose: dose) } }
        let doses = chosen.filter { merges[$0.relativeSeconds] == nil }
        // A cut-short read may have missed doses between the cursor and what arrived, so the
        // cursor only moves when the read was complete.
        let reviewed = complete ? candidates.map(\.dose) : []
        guard InsulinPenImport.applyMerges(confirmed, pen: pen, coreDataManager: coreDataManager),
              InsulinPenImport.write(doses, reviewed: reviewed, pen: pen, coreDataManager: coreDataManager) else { failed = true; return }
        onImported(doses.count)
        dismiss()
    }
}
