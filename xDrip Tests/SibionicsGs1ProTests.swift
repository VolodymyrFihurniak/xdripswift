//
//  SibionicsGs1ProTests.swift
//  xdripTests
//
//  The GS1 Pro frames, handshake, label and record times. Frames, codes, label fields and the session transcripts come from
//  `tools/sibionics_gs1pro_reference/run.py`, which runs Glucy's unchanged Kotlin on the JVM (and Glucy's own tests); the
//  record times are the fork's own rule, worked out by `tools/sibionics_gs1pro_reference/times.py`. Nothing here talks to
//  a real sensor and the driver was never tried on one.
//

import XCTest
@testable import xdrip

private func bytes(_ hex: Substring) -> [UInt8] {
    let characters = Array(hex.filter { $0 != " " })
    return stride(from: 0, to: characters.count, by: 2).map { UInt8(String(characters[$0 ... $0 + 1]), radix: 16)! }
}

private func bytes(_ hex: String) -> [UInt8] { bytes(hex[...]) }

private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }

private let mac = bytes("B77F87E25AF1")
private let userID = SibionicsGs1ProProtocol.userIDBytes("123456789")

// MARK: - frames and codes

final class SibionicsGs1ProProtocolTests: XCTestCase {

    func testUserIDBytesMatchTheReference() {
        let vectors = [
            "123456789": "0000000000000000075BCD15",
            "9223372036854775807": "000000007FFFFFFFFFFFFFFF",
            "9223372036854775808": "C5C29AF0C2B1BA23907CA406",
            "18446744073709551615": "2CDB26265B4DC65E3B44D694",
            "0": "000000000000000000000000",
            "abc123": "6CA13D52CA70C883E0F0BB10",
            "12a": "F66CC33674EB9C7E13C50268"
        ]
        for (value, expected) in vectors {
            XCTAssertEqual(hex(SibionicsGs1ProProtocol.userIDBytes(value)), expected, value)
        }
    }

    func testSensitivityCodeBytesMatchTheReference() {
        let vectors: [(String, String?)] = [
            ("1A2B", "31413242"),
            (" 0x458c ", "34353843"),
            ("45 8C", "34353843"),
            ("458C", "34353843"),
            ("45-8C", nil),
            ("45C", nil),
            ("xyz9", "58595A39"),
            // the reference strips a lower case "0x" only
            ("0X12AB", nil)
        ]
        for (code, expected) in vectors {
            XCTAssertEqual(SibionicsGs1ProProtocol.sensitivityCodeBytes(code).map(hex), expected, code)
        }
    }

    func testBuildersMatchTheReference() {
        let keys = SibionicsGs1ProProtocol.sessionKeys
        XCTAssertEqual(keys.map(\.label), ["cn", "eu"])
        let expected = [
            ("25E200B77F87E25AF1474B53484744553054594134353647340000000000000000075BCD1586",
             "3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD"),
            ("25E200B77F87E25AF1544845353434553054594954453436310000000000000000075BCD159E",
             "3C7EEADE2364BAD92B3F8EB810DBB1ED5EAF75E42983BAA4C0282E7BAC74E576332505DD24D5")
        ]
        for (key, frames) in zip(keys, expected) {
            let plain = SibionicsGs1ProProtocol.buildAuth(mac: mac, userIDBytes: userID, sessionKey: key.bytes)
            XCTAssertEqual(hex(plain), frames.0, key.label)
            XCTAssertEqual(SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: plain).map(hex), frames.1, key.label)
        }
        XCTAssertEqual(hex(SibionicsGs1ProProtocol.buildSysInfo(3)), "03F0030A")
        XCTAssertEqual(hex(SibionicsGs1ProProtocol.buildSysInfo(14)), "03F00EFF")
        XCTAssertEqual(hex(SibionicsGs1ProProtocol.buildSysInfo(18)), "03F012FB")
        let bindIn = SibionicsGs1ProProtocol.buildBindIn(unixSeconds: 1_700_000_000, userIDBytes: userID, sensitivityCode: bytes("34353843"))
        XCTAssertEqual(hex(bindIn), "163800F153650000000000000000075BCD1534353843E1")
        for (first, frame) in [(0, "063900000A00B7"), (43, "06392B000A008C"), (4660, "063934120A0071"), (65535, "0639FFFF0A00B9")] {
            XCTAssertEqual(hex(SibionicsGs1ProProtocol.buildHistoryRequest(first: first)), frame, "first \(first)")
        }
    }

    func testRepliesAreRead() {
        let parse = { (command: UInt8, payload: [UInt8]) in
            SibionicsGs1ProProtocol.parse(SibionicsGs3Protocol.frame(command, payload))
        }
        XCTAssertEqual(parse(0xE2, [1, 0]), .acknowledgement(replyType: 0xC0E3, result: 1, argument: 0))
        XCTAssertEqual(parse(0x39, [0, 5]), .acknowledgement(replyType: 0xC03A, result: 0, argument: 5))
        XCTAssertEqual(
            parse(0x38, [1, 0, 0x05, 0xF1, 0x53, 0x65, 0]),
            .activation(replyType: 0xC045, result: 1, argument: 0, activationSeconds: 1_700_000_005)
        )
        // a clock reply shorter than the whole subtype is not read
        XCTAssertEqual(parse(0xF0, [3, 1, 0]), .unparsed(SibionicsGs3Protocol.frame(0xF0, [3, 1, 0])))
        // a record count that the length does not hold
        XCTAssertEqual(parse(0x39, [2, 0, 0, 0, 0]), .unparsed(SibionicsGs3Protocol.frame(0x39, [2, 0, 0, 0, 0])))
        XCTAssertEqual(SibionicsGs1ProProtocol.parse([0x03, 0xF0, 0x03, 0x00]), .unparsed([0x03, 0xF0, 0x03, 0x00]))
    }

    // MARK: label

    private let label = "\u{1D}01069728316429921126052117271120" + "10LTD2260517B\u{1D}210D2S2260517FR79\u{1D}240GJ8TV9X458C"

    func testLabelFieldsMatchTheReference() throws {
        let payloads = [
            label,
            "]d201069728316429921126052117271120" + "10ltd2260517b^]210d2s2260517fr79^]240gj8tv9x458c",
            "01069728316429921126052117271120" + "10LTD2260517B" + "210D2S2260517FR79" + "240GJ8TV9X458C"
        ]
        for payload in payloads {
            let label = try SibionicsGs1ProLabel.parse(payload).get()
            XCTAssertEqual(label.batch, "LTD2260517B")
            XCTAssertEqual(label.serial, "0D2S2260517FR79")
            XCTAssertEqual(label.additional, "GJ8TV9X458C")
            XCTAssertEqual(label.connectionCode, "TV9X458C")
            XCTAssertEqual(label.sensitivityCode, "458C")
            XCTAssertEqual(label.bluetoothIdentity, "D22605TV9X")
        }
    }

    func testAnotherSensorsLabelIsRefused() {
        // no connection code (240)
        XCTAssertEqual(SibionicsGs1ProLabel.parse("01069728316429921126052117271120" + "10LTD2260517B\u{1D}210D2S2260517FR79"),
                       .failure(.otherSensorType))
        // the serial form of a Sibionics 2
        XCTAssertEqual(SibionicsGs1ProLabel.parse(label.replacingOccurrences(of: "210D2S2260517FR79", with: "21P12345678901")),
                       .failure(.otherSensorType))
        XCTAssertEqual(SibionicsGs1ProLabel.parse("4006381333931"), .failure(.notSibionicsLabel))
        // a wrong check digit
        XCTAssertEqual(SibionicsGs1ProLabel.parse(label.replacingOccurrences(of: "06972831642992", with: "06972831642993")),
                       .failure(.notSibionicsLabel))
    }

    func testTheAdvertisedNameOfTheLabelledSensorMatches() throws {
        let label = try SibionicsGs1ProLabel.parse(self.label).get()
        XCTAssertTrue(label.matches(advertisedName: "D22605TV9X"))
        XCTAssertTrue(label.matches(advertisedName: "d22605tv9x-1"))
        XCTAssertFalse(label.matches(advertisedName: "D22605TV9Y"))
        XCTAssertFalse(label.matches(advertisedName: nil))
    }
}

// MARK: - handshake and streaming, compared with the reference's own session

final class SibionicsGs1ProSessionTests: XCTestCase {

    private var now: Int64 = 1_700_000_000

    private func makeSession(keys: [String] = ["cn"], sensitivityCode: String? = "1A2B", cursor: Int = 0, verified: Bool = true) -> SibionicsGs1ProSession {
        now = 1_700_000_000
        return SibionicsGs1ProSession(
            mac: mac,
            sessionKeys: SibionicsGs1ProProtocol.sessionKeys.filter { keys.contains($0.label) },
            userIDBytes: userID,
            sensitivityCode: sensitivityCode.flatMap(SibionicsGs1ProProtocol.sensitivityCodeBytes),
            initialCursor: cursor,
            identityVerified: verified,
            now: { [unowned self] in Date(timeIntervalSince1970: TimeInterval(self.now)) }
        )
    }

    /// Replays the lines of a reference transcript that start with ">" and writes the same transcript for this session.
    private func replay(_ transcript: String, _ session: SibionicsGs1ProSession) -> String {
        var output = [String]()
        for line in transcript.split(separator: "\n") where line.hasPrefix("> ") {
            output.append(String(line))
            let parts = line.dropFirst(2).split(separator: " ")
            let actions: [SibionicsGs1ProSession.Action]
            switch parts[0] {
            case "start": actions = session.start()
            case "in": actions = session.onNotification(bytes(parts[1]))
            case "timeout": actions = session.onStepTimeout()
            case "next": actions = session.requestNextPage()
            default:
                now += Int64(parts[1])!
                continue
            }
            for action in actions {
                switch action {
                case let .send(request):
                    output.append("S " + hex(request.wire))
                case let .page(page):
                    let records = page.records.map {
                        "\($0.index):\($0.ageRecords):\($0.temperatureField):\($0.currentField):\($0.displayField):\($0.presentCState):\($0.deliveryState)"
                    }
                    output.append((["P", String(format: "%02X", page.command)] + records).joined(separator: " "))
                case .failed:
                    output.append("F")
                case .withheld, .note:
                    break
                }
            }
            output.append("= \(session.state.rawValue) \(session.hasPendingHistory)")
        }
        return output.joined(separator: "\n")
    }

    private func check(_ transcript: String, _ session: SibionicsGs1ProSession, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(replay(transcript, session), transcript.trimmingCharacters(in: .newlines), file: file, line: line)
    }

    func testAFactoryNewSensorIsActivatedAndItsHistoryAskedFor() {
        check(Self.activation, makeSession(keys: ["cn", "eu"]))
    }

    func testAnActivatedSensorIsOnlyReadFromTheCursorAndARefusedRequestIsRetried() {
        check(Self.resume, makeSession(cursor: 100))
    }

    func testTheKeysAreTriedInTurnAndThenInPlain() {
        check(Self.failover, makeSession(keys: ["cn", "eu"]))
    }

    func testASensorThatAnswersInPlainIsTalkedToInPlain() {
        check(Self.plain, makeSession(sensitivityCode: "458C"))
    }

    func testSplitAndJoinedPagesArePutTogether() {
        check(Self.fragments, makeSession(cursor: 99))
    }

    func testTheClockIsAskedThreeTimes() {
        check(Self.clockTimeouts, makeSession())
    }

    func testAFactoryNewSensorWithoutALabelIsNotActivated() {
        check(Self.noLabel, makeSession(sensitivityCode: nil))
    }

    func testAFactoryNewSensorThatTheLabelDoesNotMatchIsNotActivated() {
        check(Self.unverified, makeSession(verified: false))
    }

    func testALateClockReplyOnlyGivesTheStartTime() {
        let session = makeSession()
        check(Self.lateClock, session)
        XCTAssertEqual(session.activationSeconds, 1_699_000_000)
    }

    func testTheWithheldReasonAndTheSensitiveFramesAreMarked() {
        func actions(_ session: SibionicsGs1ProSession) -> [SibionicsGs1ProSession.Action] {
            var all = session.start()
            all += session.onNotification(bytes("1D7EEB6945"))
            // the clock of a factory new sensor
            all += session.onNotification(bytes("0A6CE96E5CE35883DA0F37AE40F768EB0BD12C52"))
            return all
        }
        func withheld(_ actions: [SibionicsGs1ProSession.Action]) -> [SibionicsGs1ProSession.Withheld] {
            actions.compactMap { if case let .withheld(reason) = $0 { return reason }; return nil }
        }
        func sensitive(_ actions: [SibionicsGs1ProSession.Action]) -> [String] {
            actions.compactMap { if case let .send(request) = $0, request.sensitive { return request.label }; return nil }
        }
        XCTAssertEqual(withheld(actions(makeSession(sensitivityCode: nil))), [.noSensitivityCode])
        XCTAssertEqual(withheld(actions(makeSession(verified: false))), [.unverifiedIdentity])
        let activating = actions(makeSession())
        XCTAssertEqual(withheld(activating), [])
        XCTAssertEqual(sensitive(activating), ["auth", "bindin-single"])
    }

    // MARK: transcripts of the reference session

    private static let activation = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> in 0A6CE96E5CE35883DA0F37AE40F768EB0BD12C52
S 0FA4EA980F865883DA6BC6FD25EF82E3A3EE1DEC4F8451
= ACTIVATE false
> in 10A4EB6959120BE6DA7B
S 1FA5EA6956E3EF
S 1A6CE496
S 1A6CF892
= STREAMING true
> in BEA5E0695CE35981D96FC3FB22E78CB265F721A372C78C91F52D287CA47DEF7D3F2F501F2149D74983C3CC24E408760D8C2EA5AFA6CCFBC9FBC45351EA96EF8C825CC52A5CE480B7E47D940906D5315955D593272EB53888EAFE710AD13D368CC0C54439A27A8A8D127AA4673B34B59DFD64DB329FF83C521DE77C3BA936D39D41FA2B18095C512777F944F677755E2A67CD0DDC715ECC6C079A884FB830FFFA924D7628FD7C3BA3
P 39 0:14:256:1284:1798:1:2 1:13:513:1541:2055:1:3 2:12:770:1798:2312:1:3 3:11:1027:2055:2569:1:3 4:10:1284:2312:2826:1:3 5:9:1541:2569:3083:1:4 6:8:1798:2826:3340:0:4 7:7:2055:3083:3597:0:4 8:6:2312:3340:3854:0:4 9:5:2569:3597:4111:0:5
S 1FA5E06956E3F5
= STREAMING true
> in 4EA5EF635CE9538FD765C9ED34FD96AC7BED3BB564CD829FFF273E6ABE67F163253546092B47D94389D5DA3EFE1668179638B3A5ACC2F1C3EDD2494BF488F596944ACF2052EE8AA1F2678E1718CF2B4F43DF992920B03EC6
P 39 10:4:2826:3854:4368:0:5 11:3:3083:4111:4625:0:5 12:2:3340:4368:4882:0:5 13:1:3597:4625:5139:0:6 14:0:3854:4882:5396:1:6
= STREAMING false
> advance 10
> next
= STREAMING false
> advance 25
> next
S 1FA5E46956E3F1
= STREAMING true
> in 0EAEEB665CEC4892C878D2E833F89DA174E030B063C68EAD
P 32 15:0:4111:5139:5653:1:6
= STREAMING true
> advance 100
> next
S 1FA5E56956E3F0
= STREAMING true
"""
    private static let resume = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> in 0A6CE96E5C23F6C7BF0F37AE40F768EB0BD12C45
S 1FA58E6956E30B
S 1A6CE496
S 1A6CF892
= STREAMING true
> in 1DA5EA6CE2
= STREAMING false
> advance 31
> next
S 1FA58E6956E30B
= STREAMING true
> in 1DA5EA6B9D
= STREAMING false
> advance 100
> next
= STREAMING false
"""
    private static let failover = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEA6D4A
S 3C7EEADE2364BAD92B3F8EB810DBB1ED5EAF75E42983BAA4C0282E7BAC74E576332505DD24D5
= AUTH false
> timeout
S 25E200B77F87E25AF1474B53484744553054594134353647340000000000000000075BCD1586
= AUTH false
> timeout
F
= FAILED false
"""
    private static let plain = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> timeout
S 25E200B77F87E25AF1474B53484744553054594134353647340000000000000000075BCD1586
= AUTH false
> in 04E2010019
S 03F0030A
= CLOCK false
> in 13F00307000000000064F1536518ED53652A00FF
S 163800F153650000000000000000075BCD1534353843E1
= ACTIVATE false
> in 093800030000000000BC
F
= FAILED false
"""
    private static let fragments = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> in 0A6CE96E5C23F6C7BF0F37AE40F768EB0BD12C45
S 1FA5896956E30C
S 1A6CE496
S 1A6CF892
= STREAMING true
> in 3EA5E80D5C
= STREAMING true
> in 873DE5BD03AF974E83E8D6018B5DDF
= STREAMING true
> in 0EA3E8F599414410C0198B1943532C63454CD4FE
P 39 100:8:25956:26984:27498:1:3 101:7:26213:27241:27755:1:4
= STREAMING true
> in 1DA5EB699E
= STREAMING true
> in 6EA5ED0F5C853FEBB301AD914881EAC81F895FD908A1E6FB9B434216C21B950741512A654723BD27EDA9A64282720C73F254DFC9C0A695A791AE353790EC91F2F826A34C368AEEDD8E1BF2737CAB4F232FB3F54D44DB52E28C980B70AF434CF6A6A32E53CC10E0EB7400DE19454ECFFB9B0EB15CF1FF34F0
P 39 102:6:26470:27498:28012:0:4 103:5:26727:27755:28269:0:4 104:4:26984:28012:28526:0:4 105:3:27241:28269:28783:0:5 106:2:27498:28526:29040:0:5 107:1:27755:28783:29297:0:5 108:0:28012:29040:29554:0:5
= STREAMING false
> in 0EAEEB045C8E36ECAA1AB48E519AF3CF168256D601C68E930EAEEB075C8D37F3AB19B5895099F2C0178157D100C68E62
P 32 109:0:28269:29297:29811:0:6
P 32 110:0:28526:29554:30068:1:6
= STREAMING false
"""
    private static let clockTimeouts = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> timeout
S 1A6CE963
= CLOCK false
> timeout
S 1A6CE963
= CLOCK false
> timeout
F
= FAILED false
"""
    private static let noLabel = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> in 0A6CE96E5CE35883DA0F37AE40F768EB0BD12C52
S 1FA5EA6956E3EF
S 1A6CE496
S 1A6CF892
= STREAMING true
> in 1DA5EA6FE1
= STREAMING false
> advance 100
> next
= STREAMING false
"""
    private static let unverified = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> in 0A6CE96E5CE35883DA0F37AE40F768EB0BD12C52
S 1FA5EA6956E3EF
S 1A6CE496
S 1A6CF892
= STREAMING true
> in 1EA5EA695CE35843
P 39
= STREAMING false
> advance 31
> next
S 1FA5EA6956E3EF
= STREAMING true
"""
    private static let lateClock = """
> start
S 3C7EEADE2364BAD92B2C8DAE6DA8C1ED5EAF75EC49F3B8D5C5282E7BAC74E576332505DD24CD
= AUTH false
> in 1D7EEB6945
S 1A6CE963
= CLOCK false
> timeout
S 1A6CE963
= CLOCK false
> in 0A6CE96E5C23F6C7BF0F37AE40F768EB0BD12C45
S 1FA5EA6956E3EF
S 1A6CE496
S 1A6CF892
= STREAMING true
> in 0A6CE96E5C22F6C7BF0F37AE40F768EB0BD12C4A
= STREAMING true
"""
}

// MARK: - record times and storage

final class SibionicsGs1ProPageProcessorTests: XCTestCase {

    private let activation: Int64 = 1_700_000_000

    /// A record with the sensor's value `display` (mmol/L x 10) and the same raw value, ready to be forwarded.
    private func record(_ index: Int, display: Int, age: Int) -> SibionicsGs3Protocol.Record {
        // the cipher layer is a key stream, so encrypting is decrypting
        let current = SibionicsGs3Protocol.decryptGlucoseField(display)
        var raw = [UInt8](repeating: 0, count: 16)
        for (offset, value) in [(0, 370), (4, current), (6, display)] {
            raw[offset] = UInt8(value & 0xFF)
            raw[offset + 1] = UInt8(value >> 8)
        }
        raw[11] = 0x04
        return SibionicsGs3Protocol.Record(index: index, glucoseX10: display, trend: .notDetermined, ageRecords: age, raw: raw)
    }

    /// `indexes` in one history page, the sensor holding records up to `last`.
    private func page(_ indexes: [Int], last: Int, display: Int = 72) -> SibionicsGs1ProProtocol.Page {
        SibionicsGs1ProProtocol.Page(
            command: SibionicsGs1ProProtocol.cmdGetData,
            startIndex: indexes[0],
            trailer: last - indexes[indexes.count - 1],
            records: indexes.map { record($0, display: display, age: last - $0) }
        )
    }

    /// Arrival time, `seconds` after the activation.
    private func arrival(_ seconds: Int64) -> Int64 { (activation + seconds) * 1000 }

    private func seconds(_ readings: [SibionicsGs3Reading]) -> [Int64] {
        readings.map { $0.sampleMilliseconds / 1000 - activation }
    }

    /// Like the reference (`run.py`, "policy-first-record"), the record of the activation minute itself is not used.
    func testRecordsAreOneMinuteApartFromTheActivation() {
        let processor = SibionicsGs1ProPageProcessor(progress: SibionicsGs1ProProgress())
        let outcome = processor.process(page([0, 1, 2], last: 2), activationSeconds: activation, arrival: arrival(150))
        XCTAssertEqual(seconds(outcome.readings), [60, 120])
        XCTAssertEqual(outcome.readings.map(\.index), [1, 2])
        XCTAssertEqual(outcome.readings.compactMap(\.autoMgdl), [129.6, 129.6])
        XCTAssertEqual(outcome.shiftMilliseconds, 0)
        XCTAssertFalse(outcome.held)
        XCTAssertEqual(processor.progress.watermark, 2)
        XCTAssertEqual(processor.progress.latestIndex, 2)
        XCTAssertEqual(processor.progress.latestReadingMilliseconds, arrival(120))
        XCTAssertNil(processor.progress.shiftMilliseconds)
    }

    func testNothingIsStoredWithoutTheActivationTime() {
        let processor = SibionicsGs1ProPageProcessor(progress: SibionicsGs1ProProgress())
        let outcome = processor.process(page([0, 1], last: 1), activationSeconds: 0, arrival: arrival(90))
        XCTAssertTrue(outcome.readings.isEmpty)
        XCTAssertEqual(processor.progress, SibionicsGs1ProProgress())
    }

    func testASensorClockAheadIsMovedBackAndTheMoveOnlyChangesWhenItMust() {
        let processor = SibionicsGs1ProPageProcessor(progress: SibionicsGs1ProProgress())
        let first = processor.process(page([99, 100], last: 100), activationSeconds: activation, arrival: arrival(5910))
        XCTAssertEqual(seconds(first.readings), [5850, 5910])
        XCTAssertEqual(first.shiftMilliseconds, 90_000)
        XCTAssertEqual(processor.progress.shiftMilliseconds, 90_000)
        // a second later than a minute after: the move stays, so the minutes stay 60 s apart
        let second = processor.process(page([101], last: 101), activationSeconds: activation, arrival: arrival(5971))
        XCTAssertEqual(seconds(second.readings), [5970])
        XCTAssertEqual(second.shiftMilliseconds, 90_000)
        // the phone's clock was corrected: more than a record too much
        let third = processor.process(page([102], last: 102), activationSeconds: activation, arrival: arrival(6100))
        XCTAssertEqual(seconds(third.readings), [6100])
        XCTAssertEqual(third.shiftMilliseconds, 20_000)
    }

    func testAPhoneClockThatWentBackHoldsThePage() {
        let processor = SibionicsGs1ProPageProcessor(progress: SibionicsGs1ProProgress())
        let first = processor.process(page([9, 10], last: 10), activationSeconds: activation, arrival: arrival(605))
        XCTAssertEqual(seconds(first.readings), [540, 600])
        let held = processor.process(page([11], last: 11), activationSeconds: activation, arrival: arrival(665 - 3600))
        XCTAssertTrue(held.held)
        XCTAssertTrue(held.readings.isEmpty)
        XCTAssertEqual(processor.progress.latestIndex, 10)
        let again = processor.process(page([11], last: 11), activationSeconds: activation, arrival: arrival(665))
        XCTAssertFalse(again.held)
        XCTAssertEqual(seconds(again.readings), [660])
    }

    func testTheNextStartGoesOnFromTheSavedProgress() throws {
        let processor = SibionicsGs1ProPageProcessor(progress: SibionicsGs1ProProgress())
        _ = processor.process(page([0, 1, 2], last: 2), activationSeconds: activation, arrival: arrival(150))
        let saved = try JSONDecoder().decode(SibionicsGs1ProProgress.self, from: JSONEncoder().encode(processor.progress))
        XCTAssertEqual(saved, processor.progress)
        let next = SibionicsGs1ProPageProcessor(progress: saved)
        // records that were stored before are not given to xDrip again
        let outcome = next.process(page([1, 2, 3], last: 3), activationSeconds: activation, arrival: arrival(200))
        XCTAssertEqual(outcome.readings.map(\.index), [3])
        XCTAssertEqual(next.progress.watermark, 3)
    }
}

// MARK: - what is checked about a sensor

final class SibionicsGs1ProPolicyTests: XCTestCase {

    func testOnlyTheGS1ProModelsAreAccepted() {
        for model in ["GS1p-12", "GS1P", "gs1h-3"] {
            XCTAssertTrue(SibionicsGs1ProPolicy.isGs1ProModel(model), model)
        }
        for model in ["GS1", "GS3", "", "Sibionics"] {
            XCTAssertFalse(SibionicsGs1ProPolicy.isGs1ProModel(model), model)
        }
    }

    func testAScannedLabelHasToMatchTheNameOrTheSerialNumber() throws {
        let label = try SibionicsGs1ProLabel.parse(
            "01069728316429921126052117271120" + "10LTD2260517B\u{1D}210D2S2260517FR79\u{1D}240GJ8TV9X458C"
        ).get()
        XCTAssertTrue(SibionicsGs1ProPolicy.isIdentityVerified(label: nil, advertisedName: "anything", serialNumber: nil))
        XCTAssertTrue(SibionicsGs1ProPolicy.isIdentityVerified(label: label, advertisedName: "D22605TV9X", serialNumber: "B7:7F:87:E2:5A:F1"))
        XCTAssertTrue(SibionicsGs1ProPolicy.isIdentityVerified(label: label, advertisedName: "other", serialNumber: "0d2s2260517fr79"))
        XCTAssertFalse(SibionicsGs1ProPolicy.isIdentityVerified(label: label, advertisedName: "D22605AAAA", serialNumber: "B7:7F:87:E2:5A:F1"))
        XCTAssertFalse(SibionicsGs1ProPolicy.isIdentityVerified(label: label, advertisedName: nil, serialNumber: nil))
    }
}
