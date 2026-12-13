//
//  Sibionics2ProtocolTests.swift
//  xdripTests
//

import CoreBluetooth
import XCTest
@testable import xdrip

final class Sibionics2ProtocolTests: XCTestCase {
    private let testBluetoothAddress = "02:00:00:00:00:01"
    private let testBluetoothAddressBytes: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x00, 0x01]
    private let codec = Sibionics2ProtocolCodec()

    private func encryptedFrame(_ bytesWithoutChecksum: [UInt8]) -> Data {
        var bytes = bytesWithoutChecksum
        bytes.append(0 &- bytes.reduce(UInt8(0), { $0 &+ $1 }))
        return codec.encrypt(Data(bytes))
    }

    private func assertCommand(_ data: Data?, equals expected: [UInt8], file: StaticString = #filePath, line: UInt = #line) {
        guard let data else {
            XCTFail("Expected command", file: file, line: line)
            return
        }
        let plaintext = [UInt8](codec.decrypt(data))
        XCTAssertEqual(Array(plaintext.dropLast()), expected, file: file, line: line)
        XCTAssertEqual(plaintext.reduce(UInt8(0), { $0 &+ $1 }), 0, file: file, line: line)
    }

    func testRC4MatchesKnownVectorAndUsesFreshState() {
        let zeros = Data(repeating: 0, count: 12)
        let expected: [UInt8] = [0x27, 0xF7, 0x6F, 0xD9, 0x08, 0x73, 0x58, 0xDC, 0xBD, 0x81, 0x86, 0x03]
        XCTAssertEqual([UInt8](codec.encrypt(zeros)), expected)
        XCTAssertEqual(codec.encrypt(zeros), codec.encrypt(zeros))
        XCTAssertEqual(codec.decrypt(Data(expected)), zeros)
    }

    func testSibionics2IdentityDerivesEcoSessionKey() {
        XCTAssertEqual(codec.deriveSessionKey(), Data("GKSHGDU0TYA456G4".utf8))
        XCTAssertEqual(Sibionics2ProtocolCodec.serviceUUID.uuidString, "FF30")
        XCTAssertEqual(Sibionics2ProtocolCodec.notifyUUID.uuidString, "FF31")
        XCTAssertEqual(Sibionics2ProtocolCodec.writeUUID.uuidString, "FF32")
    }

    func testExplicitDeviceVariantsUseTheirOwnV120SessionKeys() {
        XCTAssertEqual(SibionicsDeviceVariant.sibionics1.rawValue, 1)
        XCTAssertEqual(SibionicsDeviceVariant.sibionics2.rawValue, 2)
        XCTAssertEqual(codec.deriveSessionKey(variant: .sibionics1), Data("THE544U0TYITE461".utf8))
        XCTAssertEqual(codec.deriveSessionKey(variant: .sibionics2), codec.deriveSessionKey())
    }

    func testAuthenticationKeyGroupsLeadWithTheConfiguredVariant() {
        XCTAssertEqual(codec.deriveSessionKey(group: .eco), Data("GKSHGDU0TYA456G4".utf8))
        XCTAssertEqual(codec.deriveSessionKey(group: .sijoy), Data("THE544U0TYITE461".utf8))
        XCTAssertEqual(codec.deriveSessionKey(group: .hematonix), Data("LQSS54U0RURUA99J".utf8))
        XCTAssertEqual(Sibionics2KeyGroup.authenticationOrder(for: .sibionics2), [.eco, .sijoy, .hematonix])
        XCTAssertEqual(Sibionics2KeyGroup.authenticationOrder(for: .sibionics1), [.sijoy, .hematonix, .eco])
        for variant in [SibionicsDeviceVariant.sibionics1, .sibionics2] {
            XCTAssertEqual(Set(Sibionics2KeyGroup.authenticationOrder(for: variant)), Set(Sibionics2KeyGroup.allCases))
        }
    }

    func testV120ParserRecognizesPlainAuthenticationRequiredMarker() {
        guard case .authenticationRequired = codec.parseV120(Data([0x23, 0xF7, 0x6F, 0xD9, 0xF4])) else {
            return XCTFail("Expected the plain V120 authentication marker")
        }
    }

    func testHandshakeAnswersRepeatedDataRequestAndEarlyStreamingReady() {
        let now = Date(timeIntervalSince1970: 0x6553F100)
        var repeated = Sibionics2Handshake(macAddress: [UInt8](repeating: 0, count: 6),
                                           sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                           lastDeliveredIndex: 0x1234)
        _ = repeated.start(at: now)
        XCTAssertTrue(repeated.isAwaitingAuthentication)
        _ = repeated.receive(.authenticationAccepted, at: now)
        XCTAssertFalse(repeated.isAwaitingAuthentication)
        assertCommand(repeated.receive(.dataRequested, at: now), equals: [0x06, 0x08, 0x34, 0x12, 0, 0])
        assertCommand(repeated.receive(.dataRequested, at: now), equals: [0x06, 0x08, 0x34, 0x12, 0, 0])
        XCTAssertNil(repeated.receive(.streamingReady, at: now))
        XCTAssertTrue(repeated.isStreaming)
        XCTAssertNil(repeated.receive(.dataRequested, at: now))

        var earlyReady = Sibionics2Handshake(macAddress: [UInt8](repeating: 0, count: 6),
                                             sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                             lastDeliveredIndex: nil)
        _ = earlyReady.start(at: now)
        XCTAssertNil(earlyReady.receive(.streamingReady, at: now), "Ready before auth must be ignored")
        XCTAssertFalse(earlyReady.isStreaming)
        _ = earlyReady.receive(.authenticationAccepted, at: now)
        XCTAssertNil(earlyReady.receive(.streamingReady, at: now))
        XCTAssertTrue(earlyReady.isStreaming)
    }

    func testChineseRequestIsPlaintextWithLittleEndianCursorAndReversedMAC() {
        let chinese = Sibionics1ChineseProtocolCodec()
        let request = chinese.buildDataRequestPacket(lastIndex: 0x1234, macAddress: testBluetoothAddressBytes)
        XCTAssertEqual([UInt8](request), [
            0xAA, 0x55, 0x07, 0x34, 0x12, 0x01, 0, 0, 0, 0, 0x02,
            0, 0, 0, 0, 0, 0, 0, 0, 0xB1
        ])
        XCTAssertEqual(request.reduce(UInt8(0), { $0 &+ $1 }), 0)
        let initial = [UInt8](chinese.buildDataRequestPacket(lastIndex: 0, macAddress: []))
        XCTAssertEqual(initial[3], 1, "Chinese cursors start at one")
        XCTAssertEqual(initial[4], 0)
        XCTAssertEqual(Array(initial[5..<11]), [UInt8](repeating: 0, count: 6))
        XCTAssertEqual(initial.reduce(UInt8(0), { $0 &+ $1 }), 0)
    }

    func testChineseResponseDecodesBigEndianMeasurementsAndRelativeHistoryTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Seven big-endian words per entry; status is not a V120 trend byte.
        let frame = chineseFrame([
            0xAA, 0x55, 0x09, 0x02,
            0x12, 0x34, 0x01, 0x25, 0x01, 0xF4, 0x00, 0x53, 0x00, 0x20, 0x00, 0x02, 0x00, 0x0A,
            0x12, 0x36, 0x01, 0x26, 0x01, 0xF5, 0x00, 0x54, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x05
        ])
        guard case .readings(let readings) = Sibionics1ChineseProtocolCodec().parse(frame, at: now) else {
            return XCTFail("Expected two Chinese readings")
        }
        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(readings[0].index, 0x1234)
        XCTAssertEqual(readings[0].temperatureC, 29.3)
        XCTAssertEqual(readings[0].impedance, 500)
        XCTAssertEqual(readings[0].rawMmol, 8.3)
        XCTAssertEqual(readings[0].trend, .notDetermined)
        XCTAssertEqual(readings[0].reindex, 2)
        XCTAssertEqual(readings[0].eventTime, now.addingTimeInterval(-110))
        XCTAssertEqual(readings[1].index, 0x1236)
        XCTAssertEqual(readings[1].reindex, 0)
        XCTAssertEqual(readings[1].eventTime, now, "Positive firmware offsets cannot move readings into the future")
    }

    func testChineseParserDistinguishesChecksummedEchoAndExactV120Marker() {
        let chinese = Sibionics1ChineseProtocolCodec()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = chinese.buildDataRequestPacket(lastIndex: 1, macAddress: testBluetoothAddressBytes)
        guard case .requestEcho = chinese.parse(request, at: now) else {
            return XCTFail("A request echo must not confirm Chinese data")
        }
        let marker = Data([0x23, 0xF7, 0x6F, 0xD9, 0xF4])
        XCTAssertEqual(codec.decrypt(marker), Data([0x04, 0, 0, 0, 0xFC]))
        guard case .v120AuthRequired = chinese.parse(marker, at: now) else {
            return XCTFail("Expected encrypted V120 marker")
        }
        guard case .readings(let readings) = chinese.parse(chineseFrame([0xAA, 0x55, 0x09, 0]), at: now) else {
            return XCTFail("A valid zero-entry response is a Chinese response")
        }
        XCTAssertTrue(readings.isEmpty)
    }

    func testChineseEchoSaysWhetherTheSensorAcceptsTheAddress() {
        // Echoes from a user's trace: the working address drew 01 01 in all 824 echoes, every
        // wrong one 00 00.
        let accepted = Data([0xAA, 0x55, 0x07, 0x01, 0x01] + [UInt8](repeating: 0, count: 14) + [0xF8])
        let refused = Data([0xAA, 0x55, 0x07, 0x00, 0x00] + [UInt8](repeating: 0, count: 14) + [0xFA])
        XCTAssertEqual(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(accepted), true)
        XCTAssertEqual(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(refused), false)
        // Both are still request echoes for the protocol logic.
        let chinese = Sibionics1ChineseProtocolCodec()
        for frame in [accepted, refused] {
            guard case .requestEcho = chinese.parse(frame, at: Date()) else { return XCTFail("Echo not recognized") }
        }
        // Anything else says nothing about the address.
        XCTAssertNil(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(Data([0xAA, 0x55, 0x07])))
        XCTAssertNil(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(Data([0xAA, 0x55, 0x07, 0x01, 0x00])))
        XCTAssertNil(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(Data([0xAA, 0x55, 0x09, 0x01, 0x01])))
        XCTAssertNil(Sibionics1ChineseProtocolCodec.echoAcceptsAddress(Data([0x23, 0xF7, 0x6F, 0xD9, 0xF4])))
    }

    func testALostLinkDoesNotMoveAwayFromAWorkingAddress() {
        let policy = Sibionics2ConnectionPolicy.self
        // Chinese: an echo answers the question; a link lost within seconds of the request says nothing.
        XCTAssertFalse(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: true, secondsSinceRequest: 600,
                                                                 addressIsConfirmed: false, sessionsWithoutReadings: 5))
        XCTAssertFalse(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: false, secondsSinceRequest: 2,
                                                                 addressIsConfirmed: false, sessionsWithoutReadings: 1))
        XCTAssertFalse(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: false, secondsSinceRequest: nil,
                                                                 addressIsConfirmed: false, sessionsWithoutReadings: 1))
        // A silent sensor that had time to answer: an unconfirmed address is left at once,
        // a confirmed one only after three such sessions in a row.
        XCTAssertTrue(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: false, secondsSinceRequest: 30,
                                                                addressIsConfirmed: false, sessionsWithoutReadings: 1))
        XCTAssertFalse(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: false, secondsSinceRequest: 30,
                                                                 addressIsConfirmed: true, sessionsWithoutReadings: 2))
        XCTAssertTrue(policy.shouldTryNextAuthenticationAddress(chinese: true, echoReceived: false, secondsSinceRequest: 30,
                                                                addressIsConfirmed: true, sessionsWithoutReadings: 3))
        // V120 accepts any address, so a session without readings counts, still sparing a confirmed one.
        XCTAssertTrue(policy.shouldTryNextAuthenticationAddress(chinese: false, echoReceived: false, secondsSinceRequest: 2,
                                                                addressIsConfirmed: false, sessionsWithoutReadings: 1))
        XCTAssertFalse(policy.shouldTryNextAuthenticationAddress(chinese: false, echoReceived: false, secondsSinceRequest: 2,
                                                                 addressIsConfirmed: true, sessionsWithoutReadings: 2))
        XCTAssertTrue(policy.shouldTryNextAuthenticationAddress(chinese: false, echoReceived: false, secondsSinceRequest: 2,
                                                                addressIsConfirmed: true, sessionsWithoutReadings: 3))
    }

    func testChineseParserRejectsCorruptAndTruncatedPayloadsLikeJuggluco() {
        let chinese = Sibionics1ChineseProtocolCodec()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = chineseFrame([0xAA, 0x55, 0x09, 1] + [UInt8](repeating: 0, count: 14))
        var corrupt = response
        corrupt[5] ^= 1
        let malformed = [
            Data(), Data([0xAA, 0x55, 0x09]), corrupt, Data(response.dropLast()),
            chineseFrame([0xAA, 0x55, 0x09, 2] + [UInt8](repeating: 0, count: 14)),
            chineseFrame([0xAA, 0x55, 0x08, 0]),
            Data([0x23, 0xF7, 0x6F, 0xD9, 0xF4, 0]), Data([0x23, 0xF7, 0x6F, 0xD9, 0xF5])
        ]
        for frame in malformed {
            guard case .malformed = chinese.parse(frame, at: now) else {
                XCTFail("Accepted malformed frame: \(frame as NSData)")
                continue
            }
        }
        // JugglucoNG treats any AA55 07 frame as the echo and accepts trailing bytes after
        // the declared entries, provided the frame checksum holds.
        let echo = chinese.buildDataRequestPacket(lastIndex: 1, macAddress: [])
        var corruptEcho = echo
        corruptEcho[5] ^= 1
        for frame in [corruptEcho, Data(echo.dropLast()), Data([0xAA, 0x55, 0x07])] {
            guard case .requestEcho = chinese.parse(frame, at: now) else {
                XCTFail("Echo not recognized: \(frame as NSData)")
                continue
            }
        }
        guard case .readings(let padded) = chinese.parse(chineseFrame([0xAA, 0x55, 0x09, 0, 0]), at: now) else {
            return XCTFail("A checksummed frame with trailing bytes is a Chinese response")
        }
        XCTAssertTrue(padded.isEmpty)
    }

    func testConfirmedProtocolModePersistsPerPeripheralUUIDAndCanBeCleared() throws {
        let suiteName = "Sibionics1ProtocolMode.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let identifier = UUID().uuidString
        let other = UUID().uuidString
        XCTAssertNil(Sibionics2Configuration.protocolMode(for: identifier, userDefaults: defaults))
        XCTAssertTrue(Sibionics2Configuration.setProtocolMode(.chinese, for: identifier, userDefaults: defaults))
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertEqual(Sibionics2Configuration.protocolMode(for: identifier.lowercased(), userDefaults: reloaded), .chinese)
        XCTAssertNil(Sibionics2Configuration.protocolMode(for: other, userDefaults: reloaded))
        XCTAssertTrue(Sibionics2Configuration.setProtocolMode(.v120, for: identifier, userDefaults: reloaded))
        XCTAssertEqual(Sibionics2Configuration.protocolMode(for: identifier, userDefaults: defaults), .v120)
        XCTAssertFalse(Sibionics2Configuration.setProtocolMode(.chinese, for: "  ", userDefaults: defaults))
        XCTAssertTrue(Sibionics2Configuration.setProtocolMode(nil, for: identifier, userDefaults: defaults))
        XCTAssertNil(Sibionics2Configuration.protocolMode(for: identifier, userDefaults: defaults))
        defaults.set(99, forKey: "sibionics2.configuration.protocolMode." + identifier.lowercased())
        XCTAssertNil(Sibionics2Configuration.protocolMode(for: identifier, userDefaults: defaults))
    }

    private func chineseFrame(_ payload: [UInt8]) -> Data {
        Data(payload + [0 &- payload.reduce(UInt8(0), { $0 &+ $1 })])
    }

    func testPacketDecoderRejectsCorruptedChecksumAndTruncation() {
        let valid = encryptedFrame([0x04, 0x01, 0x00, 0x00])
        guard case .handshake(.authenticationAccepted) = codec.parseV120(valid) else {
            return XCTFail("Expected authentication response")
        }
        var damaged = [UInt8](codec.decrypt(valid))
        damaged[2] ^= 0x01
        guard case .malformed = codec.parseV120(codec.encrypt(Data(damaged))) else {
            return XCTFail("Checksum corruption was accepted")
        }
        guard case .malformed = codec.parseV120(Data(valid.dropLast())) else {
            return XCTFail("Truncated handshake was accepted")
        }
        guard case .malformed = codec.parseV120(encryptedFrame([0x04, 0x10, 0, 0])) else {
            return XCTFail("Unknown response was accepted")
        }
        // A valid checksum must not hide a truncated second record.
        let truncated = encryptedFrame([0x11, 0x08, 0x02, 0x34, 0x12, 0, 0, 0, 0,
                                        0x68, 0x01, 0xF4, 0x01, 0x48, 0, 0x20, 0])
        guard case .malformed = codec.parseV120(truncated) else {
            return XCTFail("Truncated readings were accepted")
        }
        // The sensor may include trailing status bytes. The declared frame and
        // checksum still have to be valid before its data records are accepted.
        guard case .readings(let keepalive) = codec.parseV120(
            encryptedFrame([0x0A, 0x08, 0, 0, 0, 0, 0, 0, 0, 0])
        ) else { return XCTFail("Expected a keepalive with trailing status") }
        XCTAssertTrue(keepalive.isEmpty)
        guard case .handshake(.authenticationAccepted) = codec.parseV120(
            encryptedFrame([0x04, 0x01, 0x42, 0x99])
        ) else { return XCTFail("Valid handshake with status bytes was rejected") }
    }

    func testV120ReadingsDecodeLittleEndianIndexTimeAndTrend() {
        let packet = encryptedFrame([0x19, 0x08, 0x02, 0x34, 0x12,
                                     0x00, 0xF1, 0x53, 0x65,
                                     0x68, 0x01, 0xF4, 0x01, 0x48, 0x00, 0x20, 0x00,
                                     0x72, 0x01, 0xF5, 0x01, 0x4B, 0x00, 0x30, 0x00])
        guard case .readings(let readings) = codec.parseV120(packet) else {
            return XCTFail("Expected two readings")
        }
        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(readings[0].index, 0x1234)
        XCTAssertEqual(readings[1].index, 0x1235)
        XCTAssertEqual(readings[0].eventTime.timeIntervalSince1970, 1_700_000_000)
        XCTAssertEqual(readings[1].eventTime.timeIntervalSince1970, 1_700_000_060)
        XCTAssertEqual(readings[0].temperatureC, 36.0)
        XCTAssertEqual(readings[0].impedance, 500)
        XCTAssertEqual(readings[0].rawMmol, 7.2)
        XCTAssertEqual(readings[0].trend, .stable)
        XCTAssertEqual(readings[1].trend, .falling)
        XCTAssertEqual(readings[0].reindex, 1)
        XCTAssertEqual(readings[1].reindex, 0)
    }

    func testHandshakeEmitsAuthActivationTimeSyncAndDataRequestInOrder() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var handshake = Sibionics2Handshake(macAddress: [1, 2, 3, 4, 5, 6],
                                             sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                             lastDeliveredIndex: 0x1234)
        XCTAssertNil(handshake.receive(.authenticationAccepted, at: now))
        assertCommand(handshake.start(at: now), equals: [0x19, 0x01, 0, 6, 5, 4, 3, 2, 1] + Array("GKSHGDU0TYA456G4".utf8))
        XCTAssertNil(handshake.receive(.dataRequested, at: now))
        assertCommand(handshake.receive(.authenticationAccepted, at: now), equals: [0x0A, 0x07, 0, 0xF1, 0x53, 0x65, 0xD2, 0x04, 0, 0])
        XCTAssertNil(handshake.receive(.authenticationAccepted, at: now))
        assertCommand(handshake.receive(.timeSyncNeeded, at: now), equals: [0x06, 0x03, 0, 0xF1, 0x53, 0x65])
        assertCommand(handshake.receive(.dataRequested, at: now), equals: [0x06, 0x08, 0x34, 0x12, 0, 0])
        XCTAssertNil(handshake.receive(.streamingReady, at: now))
        XCTAssertNil(handshake.receive(.authenticationAccepted, at: now))
    }

    func testBluetoothAddressOverrideUsesConfiguredAddressToBuildAuthPacket() throws {
        let suiteName = "Sibionics2AuthAddress.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let identifier = "DE1815CA-590A-1AAF-9C98-34082E80A191"
        let otherIdentifier = "another-peripheral"

        XCTAssertEqual(Sibionics2AuthenticationAddress.macBytes(for: identifier, userDefaults: defaults),
                       [UInt8](repeating: 0, count: 6))
        XCTAssertTrue(Sibionics2AuthenticationAddress.setOverride(
             " \(testBluetoothAddress.lowercased()) ", for: identifier, userDefaults: defaults
        ))
        XCTAssertEqual(Sibionics2AuthenticationAddress.override(for: identifier, userDefaults: defaults),
                       testBluetoothAddress)
        let mac = Sibionics2AuthenticationAddress.macBytes(for: identifier, userDefaults: defaults)
        XCTAssertEqual(mac, testBluetoothAddressBytes)
        XCTAssertEqual(Sibionics2AuthenticationAddress.macBytes(for: otherIdentifier, userDefaults: defaults),
                       [UInt8](repeating: 0, count: 6))
        XCTAssertEqual(
            [UInt8](codec.buildAuthPacket(macAddress: mac, sessionKey: Data("GKSHGDU0TYA456G4".utf8))),
            [0x3E, 0xF6, 0x6F, 0xD8, 0x08, 0x73, 0x58, 0xDC, 0xBF, 0xC6, 0xCD, 0x50,
             0x47, 0xF0, 0x42, 0xD9, 0xB2, 0xE7, 0xBD, 0x0D, 0x16, 0xB1, 0x57, 0xF1,
             0x4A, 0x94]
        )
    }

    func testInvalidBluetoothAddressCannotReplaceStoredAuthenticationAddress() throws {
        let suiteName = "Sibionics2AuthAddress.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let identifier = "saved-device"

        XCTAssertTrue(Sibionics2AuthenticationAddress.setOverride(
            testBluetoothAddress, for: identifier, userDefaults: defaults
        ))
        for input in [
            "02:00:00:00:00",
            "02:00:00:00:GG:01",
            "00:00:00:00:00:00",
            "02-00-00-00-00-01",
            "02::00:00:00:00:01",
            "02.00.00.00.00.01"
        ] {
            XCTAssertNil(Sibionics2AuthenticationAddress.normalize(input))
            XCTAssertFalse(Sibionics2AuthenticationAddress.setOverride(input, for: identifier, userDefaults: defaults))
            XCTAssertEqual(Sibionics2AuthenticationAddress.override(for: identifier, userDefaults: defaults),
                           testBluetoothAddress)
        }
        XCTAssertTrue(Sibionics2AuthenticationAddress.setOverride(nil, for: identifier, userDefaults: defaults))
        XCTAssertNil(Sibionics2AuthenticationAddress.override(for: identifier, userDefaults: defaults))
    }

    func testSensorCaptureCommandVectors() {
        let sessionKey = Data("GKSHGDU0TYA456G4".utf8)
        XCTAssertEqual(
            [UInt8](codec.buildAuthPacket(
                macAddress: testBluetoothAddressBytes,
                sessionKey: sessionKey
            )),
            [0x3E, 0xF6, 0x6F, 0xD8, 0x08, 0x73, 0x58, 0xDC, 0xBF, 0xC6, 0xCD, 0x50,
             0x47, 0xF0, 0x42, 0xD9, 0xB2, 0xE7, 0xBD, 0x0D, 0x16, 0xB1, 0x57, 0xF1,
             0x4A, 0x94]
        )
        XCTAssertEqual(
            [UInt8](codec.buildDataRequestPacket(lastIndex: 25_296)),
            [0x21, 0xFF, 0xBF, 0xBB, 0x08, 0x73, 0x98]
        )
    }

    func testFirstDataFrameStartsStreamingWithoutOptionalReadyAcknowledgement() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var handshake = Sibionics2Handshake(macAddress: [UInt8](repeating: 0, count: 6),
                                             sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                             lastDeliveredIndex: 0)
        XCTAssertFalse(handshake.receiveReadings())
        _ = handshake.start(at: now)
        XCTAssertFalse(handshake.receiveReadings(), "No readings before auth")
        _ = handshake.receive(.authenticationAccepted, at: now)
        _ = handshake.receive(.timeSyncNeeded, at: now)
        assertCommand(handshake.receive(.dataRequested, at: now),
                      equals: [0x06, 0x08, 0, 0, 0, 0])
        XCTAssertTrue(handshake.receiveReadings())
        XCTAssertTrue(handshake.receiveReadings())
        XCTAssertNil(handshake.receive(.streamingReady, at: now))

        var earlyData = Sibionics2Handshake(macAddress: [UInt8](repeating: 0, count: 6),
                                            sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                            lastDeliveredIndex: nil)
        _ = earlyData.start(at: now)
        _ = earlyData.receive(.authenticationAccepted, at: now)
        XCTAssertTrue(earlyData.receiveReadings(), "Some sensors stream immediately after authentication")

        var skippedTimeSync = Sibionics2Handshake(macAddress: [UInt8](repeating: 0, count: 6),
                                                  sessionKey: Data("GKSHGDU0TYA456G4".utf8),
                                                  lastDeliveredIndex: 0x1234)
        _ = skippedTimeSync.start(at: now)
        _ = skippedTimeSync.receive(.authenticationAccepted, at: now)
        assertCommand(skippedTimeSync.receive(.dataRequested, at: now),
                      equals: [0x06, 0x08, 0x34, 0x12, 0, 0])
        XCTAssertTrue(skippedTimeSync.receiveReadings())
    }

    func testFailedHistoryWriteRemainsEligibleForRetryAndProgressRequestsNextPage() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var tracker = Sibionics2HistoryRequestTracker()
        XCTAssertTrue(tracker.needsRequest(for: start, cursor: 0))
        tracker.record(for: start, cursor: 0, queued: false)
        XCTAssertTrue(tracker.needsRequest(for: start, cursor: 0))
        tracker.record(for: start, cursor: 0, queued: true)
        XCTAssertFalse(tracker.needsRequest(for: start, cursor: 0))
        XCTAssertTrue(tracker.needsRequest(for: start, cursor: 1_000))
        tracker.reset()
        XCTAssertTrue(tracker.needsRequest(for: start, cursor: 0))
    }

    func testSibionicsWriteTypeMatchesFF32Properties() {
        XCTAssertEqual(CGMSibionics2Transmitter.writeType(
            for: [.writeWithoutResponse]), .withoutResponse)
        XCTAssertEqual(CGMSibionics2Transmitter.writeType(
            for: [.write]), .withResponse)
        // The 26-byte auth packet needs an acknowledged (long) write on a 20-byte ATT payload.
        XCTAssertEqual(CGMSibionics2Transmitter.writeType(
            for: [.write, .writeWithoutResponse]), .withResponse)
        XCTAssertNil(CGMSibionics2Transmitter.writeType(for: [.read]))
    }

    func testOnlySibionics2AdvertisementNamesMatch() {
        XCTAssertTrue(Sibionics2DeviceIdentity.isSibionics2(name: "P123ABCD"))
        XCTAssertTrue(Sibionics2DeviceIdentity.isSibionics2(name: "p123-ABCD_56"))
        XCTAssertTrue(Sibionics2DeviceIdentity.isSibionics2(name: "P123456789012345"))
        for name in [nil, "", "P12ABCD", "P123", "P1234567890123456", "P12345678901234567", "P123_#ABCD",
                     "GS3-12345", "GKS2-ABCDE", "SiBionics CGM", "SiBionics 2",
                     "Sijoy CGM", "GS1ECO", "Dexcom G7"] as [String?] {
            XCTAssertFalse(Sibionics2DeviceIdentity.isSibionics2(name: name), "Unexpected match: \(name ?? "nil")")
        }
    }

    func testAuthenticationAddressAcceptsCompactAndPrivateSelectorValueFormats() {
        XCTAssertEqual(
            Sibionics2AuthenticationAddress.normalize(testBluetoothAddress.lowercased()),
            testBluetoothAddress
        )
        XCTAssertEqual(
            Sibionics2AuthenticationAddress.normalize(
                testBluetoothAddress.replacingOccurrences(of: ":", with: "")
            ),
            testBluetoothAddress
        )
        XCTAssertEqual(
            Sibionics2AuthenticationAddress.address(from: Data(testBluetoothAddressBytes)),
            testBluetoothAddress
        )
        XCTAssertEqual(
            Sibionics2AuthenticationAddress.address(from: testBluetoothAddress),
            testBluetoothAddress
        )
        XCTAssertNil(Sibionics2AuthenticationAddress.normalize("000000000000"))
        XCTAssertNil(Sibionics2AuthenticationAddress.address(from: Data(repeating: 0, count: 6)))
    }

    func testAuthenticationAddressCandidatesComeFromAdvertisementAndDeviceInformation() {
        // Company identifier followed by the address in either byte order.
        let manufacturerData = Data([0x4C, 0x05, 0xC7, 0x71, 0xB0, 0xD1, 0x5B, 0x32])
        XCTAssertEqual(Sibionics2AuthenticationAddress.advertisementCandidates(manufacturerData: manufacturerData),
                       ["C7:71:B0:D1:5B:32", "32:5B:D1:B0:71:C7"])
        XCTAssertEqual(Sibionics2AuthenticationAddress.advertisementCandidates(
            manufacturerData: Data([0x4C, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0xAA])
        ), ["01:02:03:04:05:06", "06:05:04:03:02:01", "02:03:04:05:06:AA", "AA:06:05:04:03:02"])
        XCTAssertTrue(Sibionics2AuthenticationAddress.advertisementCandidates(manufacturerData: nil).isEmpty)
        XCTAssertTrue(Sibionics2AuthenticationAddress.advertisementCandidates(
            manufacturerData: Data([0x4C, 0x05, 0x01])
        ).isEmpty)
        XCTAssertTrue(Sibionics2AuthenticationAddress.advertisementCandidates(
            manufacturerData: Data([0x4C, 0x05] + [UInt8](repeating: 0xFF, count: 6))
        ).isEmpty, "An all-FF field is padding, not an address")

        // System ID: device bytes, FFFE, then OUI, all least significant byte first.
        XCTAssertEqual(Sibionics2AuthenticationAddress.systemIDAddress(
            Data([0x32, 0x5B, 0xD1, 0xFE, 0xFF, 0xB0, 0x71, 0xC7])
        ), "C7:71:B0:D1:5B:32")
        XCTAssertNil(Sibionics2AuthenticationAddress.systemIDAddress(Data([1, 2, 3, 4, 5, 6, 7, 8])))
        // Captured from P225044UHA: 2A25 = 32 5B D1 B0 71 C7 for address C7:71:B0:D1:5B:32.
        XCTAssertEqual(Sibionics2AuthenticationAddress.serialNumberAddresses(
            Data([0x32, 0x5B, 0xD1, 0xB0, 0x71, 0xC7])
        ), ["C7:71:B0:D1:5B:32", "32:5B:D1:B0:71:C7"])
        XCTAssertEqual(Sibionics2AuthenticationAddress.serialNumberAddresses(Data("C771B0D15B32".utf8)),
                       ["C7:71:B0:D1:5B:32"])
        XCTAssertTrue(Sibionics2AuthenticationAddress.serialNumberAddresses(Data("P123ABCD".utf8)).isEmpty)
    }

    func testAuthenticationCandidatesTryDetectedThenUnverifiedThenZero() throws {
        let suiteName = "Sibionics2AuthAddress.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let identifier = "DE1815CA-590A-1AAF-9C98-34082E80A191"

        XCTAssertEqual(Sibionics2AuthenticationAddress.authenticationCandidates(for: identifier, userDefaults: defaults),
                       [nil])
        XCTAssertTrue(Sibionics2AuthenticationAddress.addCandidates(
            ["C7:71:B0:D1:5B:32", "invalid", "32:5B:D1:B0:71:C7"], for: identifier, userDefaults: defaults))
        XCTAssertFalse(Sibionics2AuthenticationAddress.addCandidates(
            ["c771b0d15b32"], for: identifier, userDefaults: defaults), "Duplicates are not stored twice")
        XCTAssertTrue(Sibionics2AuthenticationAddress.setDetected("32:5B:D1:B0:71:C7", for: identifier, userDefaults: defaults))
        XCTAssertEqual(Sibionics2AuthenticationAddress.authenticationCandidates(for: identifier, userDefaults: defaults),
                       ["32:5B:D1:B0:71:C7", "C7:71:B0:D1:5B:32", nil])
        XCTAssertEqual(Sibionics2AuthenticationAddress.macBytes(address: "C7:71:B0:D1:5B:32"),
                       [0xC7, 0x71, 0xB0, 0xD1, 0x5B, 0x32])
        XCTAssertEqual(Sibionics2AuthenticationAddress.macBytes(address: nil), [UInt8](repeating: 0, count: 6))

        XCTAssertTrue(Sibionics2AuthenticationAddress.setOverride(testBluetoothAddress, for: identifier, userDefaults: defaults))
        XCTAssertEqual(Sibionics2AuthenticationAddress.authenticationCandidates(for: identifier, userDefaults: defaults),
                       [testBluetoothAddress], "A manual address is never rotated away")

        Sibionics2AuthenticationAddress.clearAutomatic(for: identifier, userDefaults: defaults)
        XCTAssertNil(Sibionics2AuthenticationAddress.detected(for: identifier, userDefaults: defaults))
        XCTAssertTrue(Sibionics2AuthenticationAddress.candidates(for: identifier, userDefaults: defaults).isEmpty)
        XCTAssertEqual(Sibionics2AuthenticationAddress.override(for: identifier, userDefaults: defaults), testBluetoothAddress)
    }

    func testFactorySensitivityUsesJugglucoVariantFallbackWhenFactoryCodeIsMissing() {
        // JugglucoNG retries the Sibionics 2 variant token after invalid QR and BLE codes.
        XCTAssertEqual(
            Sibionics2FactorySensitivity.effectiveSensitivity(advertisedName: nil),
            1.44,
            accuracy: 0.00001
        )
        XCTAssertEqual(
            Sibionics2FactorySensitivity.effectiveSensitivity(
                advertisedName: "P225XXXX", probeCode: "invalid"
            ),
            1.44,
            accuracy: 0.00001
        )
        XCTAssertEqual(
            Sibionics2FactorySensitivity.effectiveSensitivity(advertisedName: "P2251500"),
            1.5,
            accuracy: 0.00001
        )
    }

    func testResetPacketMatchesJugglucoV120MaintenancePacket() {
        let packet = codec.buildResetPacket()
        let plaintext = [UInt8](codec.decrypt(packet))

        XCTAssertEqual(plaintext, [0x03, 0x10, 0x00, 0xED])
        XCTAssertEqual(plaintext.reduce(UInt8(0), { $0 &+ $1 }), 0)
    }

    func testBatteryLevelAcceptsOnlyOneBytePercentage() {
        XCTAssertEqual(Sibionics2Battery.percentage(from: Data([87])), 87)
        XCTAssertEqual(Sibionics2Battery.percentage(from: Data([100])), 100)
        XCTAssertNil(Sibionics2Battery.percentage(from: Data([101])))
        XCTAssertNil(Sibionics2Battery.percentage(from: Data()))
        XCTAssertNil(Sibionics2Battery.percentage(from: Data([50, 0])))
    }

    func testSibionics2CalibrationModeAndResetSettingsPersistPerPeripheral() throws {
        let suiteName = "Sibionics2ConfigurationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(Sibionics2Configuration.setCalibrationMode(.jugglucoNG, for: "sensor-A", userDefaults: defaults))
        XCTAssertEqual(Sibionics2Configuration.calibrationMode(for: "sensor-A", userDefaults: defaults), .jugglucoNG)
        XCTAssertEqual(Sibionics2Configuration.calibrationMode(for: "sensor-B", userDefaults: defaults), .xDripPlus)
        XCTAssertEqual(Sibionics2CalibrationMode.xDripPlus.calibrationHistoryDays, 4)
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoNG.calibrationHistoryDays, 23)
        Sibionics2Configuration.requestReset(for: "sensor-A", userDefaults: defaults)
        XCTAssertTrue(Sibionics2Configuration.resetRequested(for: "sensor-A", userDefaults: defaults))
        XCTAssertFalse(Sibionics2Configuration.resetRequested(for: "sensor-B", userDefaults: defaults))
        XCTAssertTrue(Sibionics2Configuration.autoResetEnabled(for: "sensor-A", userDefaults: defaults))
        XCTAssertTrue(Sibionics2Configuration.setAutoResetEnabled(false, for: "sensor-A", userDefaults: defaults))
        XCTAssertFalse(Sibionics2Configuration.autoResetEnabled(for: "sensor-A", userDefaults: defaults))
        XCTAssertTrue(Sibionics2Configuration.autoResetEnabled(for: "sensor-B", userDefaults: defaults))

        let readingTime = Date(timeIntervalSince1970: 1_800_000_000)
        Sibionics2Configuration.recordReading(
            Sibionics2AutoResetReading(glucoseMgDl: 110, timeStamp: readingTime),
            for: "sensor-A", userDefaults: defaults
        )
        Sibionics2Configuration.recordReading(
            Sibionics2AutoResetReading(glucoseMgDl: 112, timeStamp: readingTime.addingTimeInterval(60)),
            for: "sensor-A", userDefaults: defaults
        )
        XCTAssertEqual(Sibionics2Configuration.previousReading(for: "sensor-A", userDefaults: defaults)?.glucoseMgDl, 110)
        XCTAssertEqual(Sibionics2Configuration.latestReading(for: "sensor-A", userDefaults: defaults)?.glucoseMgDl, 112)
    }

    func testJugglucoCalibrationUsesOffsetThenBoundedWeightedRegression() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let single = [Sibionics2CalibrationAnchor(sensorMgDl: 150, fingerstickMgDl: 165, timeStamp: time)]
        XCTAssertEqual(
            Sibionics2JugglucoCalibrationMath.calibratedValue(180, at: time.addingTimeInterval(60), anchors: single),
            195,
            accuracy: 0.00001
        )

        let anchors = [
            Sibionics2CalibrationAnchor(sensorMgDl: 100, fingerstickMgDl: 110, timeStamp: time),
            Sibionics2CalibrationAnchor(sensorMgDl: 200, fingerstickMgDl: 220, timeStamp: time.addingTimeInterval(3600)),
        ]
        // Not 220: JugglucoNG's maths (cffd265c8) no longer snaps to the nearest fingerstick, it blends the offset of
        // all of them. Value from the unchanged CalibrationMath.kt on the JVM, scenario "legacyPair" in
        // tools/juggluco_calibration_reference/Harness.kt (the Kotlin before 2accdacd1 gave 220).
        XCTAssertEqual(
            Sibionics2JugglucoCalibrationMath.calibratedValue(200, at: time.addingTimeInterval(7200), anchors: anchors),
            219.42386831275724,
            accuracy: 1e-9
        )
    }

    func testEveryJugglucoAlgorithmUsesOffsetForOneFingerstickAndKeepsAConstantOffset() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let single = [Sibionics2CalibrationAnchor(sensorMgDl: 150, fingerstickMgDl: 165, timeStamp: time)]
        // A constant +10 mg/dL error: every fit, offset fallback and local snap agree on it.
        let line = (0..<4).map {
            Sibionics2CalibrationAnchor(sensorMgDl: 100 + Double($0) * 40,
                                        fingerstickMgDl: 110 + Double($0) * 40,
                                        timeStamp: time.addingTimeInterval(Double($0) * 3600))
        }
        for algorithm in Sibionics2JugglucoCalibrationAlgorithm.allCases {
            for weighting in Sibionics2CalibrationWeighting.allCases {
                for unit in [1, ConstantsBloodGlucose.mmollToMgdl] {
                    XCTAssertEqual(Sibionics2JugglucoCalibrationMath.calibratedValue(
                        180, at: time.addingTimeInterval(60), anchors: single,
                        algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: unit
                    ), 195, accuracy: 0.0001, "\(algorithm) \(weighting) \(unit)")
                    XCTAssertEqual(Sibionics2JugglucoCalibrationMath.calibratedValue(
                        200, at: time.addingTimeInterval(4 * 3600), anchors: line,
                        algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: unit
                    ), 210, accuracy: 0.0001, "\(algorithm) \(weighting) \(unit)")
                }
            }
        }
        // Fingersticks after the reading are ignored (locked past history), so nothing changes.
        XCTAssertEqual(Sibionics2JugglucoCalibrationMath.calibratedValue(
            180, at: time.addingTimeInterval(-60), anchors: single), 180)
    }

    /// Since JugglucoNG's unit-invariance fixes of 24-25 November 2026 the fit gives the same value in mg/dL and
    /// mmol/L. These fingersticks are the pair the fork's earlier test used to show the opposite: with the nearest
    /// one 5 mg/dL away, the old snap moved the Sane OLS result to 166.09 in mg/dL and to 165.97 in mmol/L
    /// (JugglucoNG before 2accdacd1, run on the JVM). Over the twelve sets of the vector test the old ensemble
    /// differed by up to 7.5 mg/dL between the units; the new one by under 1e-13.
    func testJugglucoCalibrationDoesNotDependOnTheDisplayUnit() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let anchors = [
            Sibionics2CalibrationAnchor(sensorMgDl: 90, fingerstickMgDl: 100, timeStamp: time),
            Sibionics2CalibrationAnchor(sensorMgDl: 180, fingerstickMgDl: 170, timeStamp: time.addingTimeInterval(3600)),
        ]
        for algorithm in Sibionics2JugglucoCalibrationAlgorithm.allCases {
            for weighting in Sibionics2CalibrationWeighting.allCases {
                let mgDl = Sibionics2JugglucoCalibrationMath.calibratedValue(
                    175, at: time.addingTimeInterval(7200), anchors: anchors,
                    algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: 1)
                let mmol = Sibionics2JugglucoCalibrationMath.calibratedValue(
                    175, at: time.addingTimeInterval(7200), anchors: anchors,
                    algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: ConstantsBloodGlucose.mmollToMgdl)
                XCTAssertTrue(mgDl.isFinite && mmol.isFinite)
                XCTAssertEqual(mgDl, mmol, accuracy: 1e-9, "\(algorithm) \(weighting)")
            }
        }
    }

    /// JugglucoNG's own `CalibrationMath.kt` (unchanged, commit cffd265c8) run on the JVM over twelve fingerstick
    /// sets, five algorithms and three weight profiles; both display units must give the Kotlin value.
    /// Regenerate with `tools/juggluco_calibration_reference/run.py` (see `JugglucoCalibrationVectors`).
    func testJugglucoCalibrationMatchesTheUnchangedKotlinVectorsInBothUnits() throws {
        let vectors = JugglucoCalibrationVectors.parse()
        XCTAssertEqual(vectors.scenarios.count, 12)
        XCTAssertEqual(vectors.expected.count, 180)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for row in vectors.expected {
            let scenario = try XCTUnwrap(vectors.scenarios[row.scenario], row.scenario)
            let algorithm = try XCTUnwrap(JugglucoCalibrationVectors.algorithm(named: row.algorithm), row.algorithm)
            let weighting = try XCTUnwrap(JugglucoCalibrationVectors.weighting(named: row.mode), row.mode)
            let anchors = scenario.anchors.map { anchor in
                Sibionics2CalibrationAnchor(sensorMgDl: anchor.sensor, fingerstickMgDl: anchor.fingerstick,
                                            timeStamp: base.addingTimeInterval(-anchor.hoursBefore * 3600))
            }
            for unit in [1, ConstantsBloodGlucose.mmollToMgdl] {
                let value = Sibionics2JugglucoCalibrationMath.calibratedValue(
                    scenario.target, at: base, anchors: anchors,
                    algorithm: algorithm, weighting: weighting, mgDlPerDisplayUnit: unit)
                XCTAssertEqual(value, row.value, accuracy: 1e-6,
                               "\(row.scenario) \(row.algorithm) \(row.mode) unit \(unit)")
            }
        }
    }

    /// JugglucoNG `AdaptiveEnsembleUnitTests`: the prediction has no jump where the nearest fingerstick changes.
    /// The thresholds are JugglucoNG's; its JVM run leaves them wide margins (largest step 0.318 mg/dL against 1.0,
    /// jumps 1.3e-4 against 0.01, 9.3e-5 and 1.2e-4 against 0.5).
    func testJugglucoCalibrationIsContinuousWhereTheNearestFingerstickChanges() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        func value(_ target: Double, _ anchors: [Sibionics2CalibrationAnchor],
                   _ algorithm: Sibionics2JugglucoCalibrationAlgorithm) -> Double {
            Sibionics2JugglucoCalibrationMath.calibratedValue(target, at: time, anchors: anchors, algorithm: algorithm)
        }
        let conflicting = [
            Sibionics2CalibrationAnchor(sensorMgDl: 100, fingerstickMgDl: 130, timeStamp: time.addingTimeInterval(-3 * 3600)),
            Sibionics2CalibrationAnchor(sensorMgDl: 160, fingerstickMgDl: 100, timeStamp: time.addingTimeInterval(-3600)),
        ]
        var previous = value(100, conflicting, .saneWeightedOLS)
        var largestStep = 0.0
        for step in 1...120 {
            let current = value(100 + Double(step) * 0.5, conflicting, .saneWeightedOLS)
            largestStep = max(largestStep, abs(current - previous))
            previous = current
        }
        XCTAssertLessThan(largestStep, 1.0)

        let pair = [
            Sibionics2CalibrationAnchor(sensorMgDl: 100, fingerstickMgDl: 120, timeStamp: time.addingTimeInterval(-2 * 3600)),
            Sibionics2CalibrationAnchor(sensorMgDl: 160, fingerstickMgDl: 140, timeStamp: time.addingTimeInterval(-3600)),
        ]
        XCTAssertLessThan(abs(value(127.5001, pair, .saneWeightedOLS) - value(127.4999, pair, .saneWeightedOLS)), 0.01)
        for algorithm in [Sibionics2JugglucoCalibrationAlgorithm.elasticTimeWeightedInterpolation, .adaptiveEnsemble] {
            XCTAssertLessThan(abs(value(130.0001, pair, algorithm) - value(129.9999, pair, algorithm)), 0.5, "\(algorithm)")
        }
    }

    func testCalibrationModesMapToJugglucoAlgorithmsAndKeepStoredValues() throws {
        XCTAssertNil(Sibionics2CalibrationMode.xDripPlus.jugglucoAlgorithm)
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoNG.rawValue, 1, "Existing saved selections must keep meaning")
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoNG.jugglucoAlgorithm, .saneWeightedOLS)
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoAdaptiveEnsemble.jugglucoAlgorithm, .adaptiveEnsemble)
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoMedianSlope.calibrationHistoryDays, 23)

        let suiteName = "Sibionics2CalibrationWeighting.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(Sibionics2Configuration.calibrationWeighting(for: "sensor-A", userDefaults: defaults), .fresh)
        XCTAssertTrue(Sibionics2Configuration.setCalibrationWeighting(.stable, for: "sensor-A", userDefaults: defaults))
        XCTAssertEqual(Sibionics2Configuration.calibrationWeighting(for: "sensor-A", userDefaults: defaults), .stable)
        XCTAssertEqual(Sibionics2Configuration.calibrationWeighting(for: "sensor-B", userDefaults: defaults), .fresh)
    }

    func testAutomaticSensorResetWaitsForStableReadingAndHonorsDisableSetting() {
        XCTAssertEqual(Sibionics2SensorProfile.expectedLifeInDays, 23)
        XCTAssertEqual(Sibionics2AutoResetPolicy.expectedSensorLifeDays, 23)
        XCTAssertEqual(Sibionics2CalibrationMode.jugglucoNG.calibrationHistoryDays, 23)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // 22 days minus four hours after activation.
        let resetWindowStartsAt = start.addingTimeInterval(1_886_400)
        let prior = Sibionics2AutoResetReading(glucoseMgDl: 119, timeStamp: resetWindowStartsAt.addingTimeInterval(-60))
        let current = Sibionics2AutoResetReading(glucoseMgDl: 120, timeStamp: resetWindowStartsAt)
        let earlier = Sibionics2AutoResetReading(glucoseMgDl: 118, timeStamp: resetWindowStartsAt.addingTimeInterval(-120))

        XCTAssertFalse(Sibionics2AutoResetPolicy.evaluate(
            now: prior.timeStamp, sensorStartDate: start, enabled: true, previous: earlier, latest: prior
        ).resetNow)
        XCTAssertTrue(Sibionics2AutoResetPolicy.evaluate(
            now: resetWindowStartsAt, sensorStartDate: start, enabled: true, previous: prior, latest: current
        ).resetNow)
        XCTAssertFalse(Sibionics2AutoResetPolicy.evaluate(
            now: resetWindowStartsAt, sensorStartDate: start, enabled: false, previous: prior, latest: current
        ).resetNow)
        XCTAssertFalse(Sibionics2AutoResetPolicy.evaluate(
            now: resetWindowStartsAt, sensorStartDate: start, enabled: true,
            previous: Sibionics2AutoResetReading(glucoseMgDl: 200, timeStamp: resetWindowStartsAt.addingTimeInterval(-60)),
            latest: Sibionics2AutoResetReading(glucoseMgDl: 205, timeStamp: resetWindowStartsAt)
        ).resetNow)
        let forcedResetTime = start.addingTimeInterval(
            Sibionics2AutoResetPolicy.expectedSensorLife - Sibionics2AutoResetPolicy.preExpiryGuard
        )
        let forced = Sibionics2AutoResetPolicy.evaluate(
            now: forcedResetTime,
            sensorStartDate: start, enabled: true, previous: nil, latest: nil
        )
        XCTAssertTrue(forced.resetNow)
        XCTAssertTrue(forced.forced)
        let forcedWhenDisabled = Sibionics2AutoResetPolicy.evaluate(
            now: forcedResetTime,
            sensorStartDate: start, enabled: false, previous: nil, latest: nil
        )
        XCTAssertTrue(forcedWhenDisabled.resetNow)
        XCTAssertTrue(forcedWhenDisabled.forced)
    }

    func testResetReminderFollowsJugglucoResetPolicy() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func hours(_ value: Double) -> Date { start.addingTimeInterval(value * 3600) }
        // Reset point 22 days (528 h), reminder 4 h before it, forced reset 4 h before 23 days (548 h).
        XCTAssertEqual(Sibionics2ResetReminder.reminderAt(sensorStartDate: start), hours(524))
        XCTAssertEqual(Sibionics2ResetReminder.hardDeadline(sensorStartDate: start), hours(548))
        XCTAssertEqual(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: start, postponedUntil: nil, lastScheduledFor: nil), hours(524))
        XCTAssertEqual(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: hours(525), postponedUntil: hours(530),
                                                                lastScheduledFor: hours(525)), hours(530))
        // Shown at 524 h: repeats at 526 h; still pending: stays.
        XCTAssertEqual(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: hours(525), postponedUntil: nil,
                                                                lastScheduledFor: hours(524)), hours(526))
        XCTAssertEqual(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: hours(523), postponedUntil: nil,
                                                                lastScheduledFor: hours(524)), hours(524))
        // A reminder of the previous sensor does not count; none once the forced reset is due.
        XCTAssertEqual(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: hours(1), postponedUntil: nil,
                                                                lastScheduledFor: hours(-10)), hours(524))
        XCTAssertNil(Sibionics2ResetReminder.nextReminderDate(sensorStartDate: start, now: hours(547.5), postponedUntil: nil,
                                                              lastScheduledFor: hours(547)))

        XCTAssertEqual(Sibionics2ResetReminder.hoursLeft(sensorStartDate: start, at: hours(524)), 4)
        XCTAssertEqual(Sibionics2ResetReminder.hoursLeft(sensorStartDate: start, at: hours(524.5)), 4)
        XCTAssertEqual(Sibionics2ResetReminder.hoursLeft(sensorStartDate: start, at: hours(529)), 19)
        XCTAssertEqual(Sibionics2ResetReminder.postponedUntil(sensorStartDate: start, now: hours(530)), hours(532))
        XCTAssertEqual(Sibionics2ResetReminder.postponedUntil(sensorStartDate: start, now: hours(547)), hours(548))

        // Postponing holds the comfortable reset, never the forced one.
        let latest = Sibionics2AutoResetReading(glucoseMgDl: 120, timeStamp: hours(530))
        let previous = Sibionics2AutoResetReading(glucoseMgDl: 119, timeStamp: hours(530).addingTimeInterval(-60))
        XCTAssertTrue(Sibionics2AutoResetPolicy.evaluate(now: hours(530), sensorStartDate: start, enabled: true,
                                                         previous: previous, latest: latest).resetNow)
        XCTAssertFalse(Sibionics2AutoResetPolicy.evaluate(now: hours(530), sensorStartDate: start, enabled: true,
                                                          previous: previous, latest: latest, postponedUntil: hours(531)).resetNow)
        XCTAssertTrue(Sibionics2AutoResetPolicy.evaluate(now: hours(548), sensorStartDate: start, enabled: true,
                                                         previous: nil, latest: nil, postponedUntil: hours(549)).forced)
    }

    func testSibionics1LifetimeIsJugglucoExtendedSessionAndVariantNamesTheSensor() {
        // JugglucoNG EXTENDED_CHINESE_LIFETIME_MS = 572 h - 19 min.
        XCTAssertEqual(Sibionics1SensorProfile.extendedLife, 2_058_060, accuracy: 0.001)
        XCTAssertEqual(Sibionics1SensorProfile.extendedLifeInDays, 23.820_138_888, accuracy: 0.000_001)
        XCTAssertEqual(Sibionics1SensorProfile.officialLifeInDays, 14)

        XCTAssertEqual(SibionicsDeviceVariant.sibionics1.productName, "Sibionics 1")
        XCTAssertEqual(SibionicsDeviceVariant.sibionics2.productName, "Sibionics 2")
        XCTAssertEqual(
            TroubleshootingLogSource(directTransmitterType: .sibionics2, detailedDescription: "Sibionics 1"),
            .sibionics1
        )
        XCTAssertEqual(TroubleshootingLogSource(directTransmitterType: .sibionics2), .sibionics2)
    }
}

/// Inputs and expected values of `testJugglucoCalibrationMatchesTheUnchangedKotlinVectorsInBothUnits`, printed by
/// `tools/juggluco_calibration_reference/run.py` from JugglucoNG's unchanged `CalibrationMath.kt` (cffd265c8).
/// `SCN|name|reading mg/dL|hours before the reading:sensor mg/dL:fingerstick mg/dL,...` and
/// `VEC|name|algorithm|weighting|expected mg/dL`.
private enum JugglucoCalibrationVectors {
    struct Anchor {
        let hoursBefore: Double
        let sensor: Double
        let fingerstick: Double
    }

    struct Scenario {
        let target: Double
        let anchors: [Anchor]
    }

    struct Row {
        let scenario: String
        let algorithm: String
        let mode: String
        let value: Double
    }

    static func algorithm(named name: String) -> Sibionics2JugglucoCalibrationAlgorithm? {
        switch name {
        case "sane_weighted_ols": return .saneWeightedOLS
        case "xdrip_median_slope": return .xDripMedianSlope
        case "time_weighted_robust_regression": return .timeWeightedRobustRegression
        case "elastic_time_weighted_interpolation": return .elasticTimeWeightedInterpolation
        case "adaptive_ensemble": return .adaptiveEnsemble
        default: return nil
        }
    }

    static func weighting(named name: String) -> Sibionics2CalibrationWeighting? {
        switch name {
        case "fresh": return .fresh
        case "balanced": return .balanced
        case "stable": return .stable
        default: return nil
        }
    }

    static func parse() -> (scenarios: [String: Scenario], expected: [Row]) {
        var scenarios = [String: Scenario]()
        var expected = [Row]()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "|").map { String($0) }
            guard let kind = parts.first else { continue }
            if kind == "SCN", parts.count == 4, let target = Double(parts[2]) {
                var anchors = [Anchor]()
                for entry in parts[3].split(separator: ",") {
                    let numbers = entry.split(separator: ":").compactMap { Double($0) }
                    if numbers.count == 3 {
                        anchors.append(Anchor(hoursBefore: numbers[0], sensor: numbers[1], fingerstick: numbers[2]))
                    }
                }
                scenarios[parts[1]] = Scenario(target: target, anchors: anchors)
            } else if kind == "VEC", parts.count == 5, let value = Double(parts[4]) {
                expected.append(Row(scenario: parts[1], algorithm: parts[2], mode: parts[3], value: value))
            }
        }
        return (scenarios, expected)
    }

    static let text = """
    SCN|juggluco|130.0|4.0:90.0:110.0,3.0:120.0:105.0,2.0:160.0:175.0,1.0:220.0:200.0
    SCN|weightSwitch|125.0|4.0:109.0:231.0,1.0:174.0:58.0
    SCN|twoAnchor|130.0|3.0:100.0:115.0,1.0:160.0:150.0
    SCN|coincident|120.0|2.0:120.0:130.0,1.0:120.0:145.0
    SCN|tightFit|130.0|3.0:100.01:100.02,2.0:130.01:130.02,1.0:160.01:160.02
    SCN|tightCluster|130.0|2.0:128.0:130.0,1.0:132.0:135.0
    SCN|oldAnchors|130.0|48.0:100.0:115.0,24.0:160.0:150.0
    SCN|nearlyCoincident|130.0|3.0:100.0:110.0,1.0:100.0001:110.0001
    SCN|forkGap|175.0|2.0:90.0:100.0,1.0:180.0:170.0
    SCN|constantOffset|200.0|4.0:100.0:110.0,3.0:140.0:150.0,2.0:180.0:190.0,1.0:220.0:230.0
    SCN|fiveSticks|150.0|70.0:96.0:104.0,52.0:131.0:120.0,30.0:175.0:168.0,11.0:142.0:151.0,2.5:110.0:122.0
    SCN|fourteen|140.0|1.0:80.0:81.0,5.5:91.0:94.45,10.0:102.0:107.89999999999999,14.5:113.0:112.35,19.0:124.0:125.80000000000001,23.5:135.0:139.25,28.0:146.0:143.7,32.5:157.0:157.15,37.0:168.0:170.6,41.5:179.0:175.04999999999998,46.0:190.0:188.5,50.5:201.0:201.95,55.0:212.0:206.39999999999998,59.5:223.0:219.85
    VEC|juggluco|sane_weighted_ols|fresh|133.1670692622113
    VEC|juggluco|sane_weighted_ols|balanced|133.1440213644525
    VEC|juggluco|sane_weighted_ols|stable|133.1386124439942
    VEC|juggluco|xdrip_median_slope|fresh|134.73901098901098
    VEC|juggluco|xdrip_median_slope|balanced|134.73901098901098
    VEC|juggluco|xdrip_median_slope|stable|134.73901098901098
    VEC|juggluco|time_weighted_robust_regression|fresh|133.04646224740998
    VEC|juggluco|time_weighted_robust_regression|balanced|133.0955531888265
    VEC|juggluco|time_weighted_robust_regression|stable|133.11410430356094
    VEC|juggluco|elastic_time_weighted_interpolation|fresh|131.357573616885
    VEC|juggluco|elastic_time_weighted_interpolation|balanced|131.38419581451933
    VEC|juggluco|elastic_time_weighted_interpolation|stable|131.39466745527508
    VEC|juggluco|adaptive_ensemble|fresh|132.1478268282397
    VEC|juggluco|adaptive_ensemble|balanced|132.1624965005531
    VEC|juggluco|adaptive_ensemble|stable|132.16877454300433
    VEC|weightSwitch|sane_weighted_ols|fresh|111.64953625794465
    VEC|weightSwitch|sane_weighted_ols|balanced|118.20972231106904
    VEC|weightSwitch|sane_weighted_ols|stable|120.55034841568184
    VEC|weightSwitch|xdrip_median_slope|fresh|134.60000000000002
    VEC|weightSwitch|xdrip_median_slope|balanced|134.60000000000002
    VEC|weightSwitch|xdrip_median_slope|stable|134.60000000000002
    VEC|weightSwitch|time_weighted_robust_regression|fresh|123.24959279947595
    VEC|weightSwitch|time_weighted_robust_regression|balanced|128.93634604094095
    VEC|weightSwitch|time_weighted_robust_regression|stable|130.9382158207649
    VEC|weightSwitch|elastic_time_weighted_interpolation|fresh|153.64527169412133
    VEC|weightSwitch|elastic_time_weighted_interpolation|balanced|161.53482226911066
    VEC|weightSwitch|elastic_time_weighted_interpolation|stable|164.2246181334355
    VEC|weightSwitch|adaptive_ensemble|fresh|137.3024203981354
    VEC|weightSwitch|adaptive_ensemble|balanced|142.80538573098863
    VEC|weightSwitch|adaptive_ensemble|stable|144.7138690702542
    VEC|twoAnchor|sane_weighted_ols|fresh|132.07876466867143
    VEC|twoAnchor|sane_weighted_ols|balanced|132.16430019559527
    VEC|twoAnchor|sane_weighted_ols|stable|132.19459732994386
    VEC|twoAnchor|xdrip_median_slope|fresh|132.5
    VEC|twoAnchor|xdrip_median_slope|balanced|132.5
    VEC|twoAnchor|xdrip_median_slope|stable|132.5
    VEC|twoAnchor|time_weighted_robust_regression|fresh|132.35258766964373
    VEC|twoAnchor|time_weighted_robust_regression|balanced|132.4335918582853
    VEC|twoAnchor|time_weighted_robust_regression|stable|132.46204538589404
    VEC|twoAnchor|elastic_time_weighted_interpolation|fresh|132.40706164695294
    VEC|twoAnchor|elastic_time_weighted_interpolation|balanced|132.43255750537895
    VEC|twoAnchor|elastic_time_weighted_interpolation|stable|132.44211626736825
    VEC|twoAnchor|adaptive_ensemble|fresh|132.2720224794664
    VEC|twoAnchor|adaptive_ensemble|balanced|132.3148348452322
    VEC|twoAnchor|adaptive_ensemble|stable|132.33019668673458
    VEC|coincident|sane_weighted_ols|fresh|138.5044526538532
    VEC|coincident|sane_weighted_ols|balanced|138.3699377075829
    VEC|coincident|sane_weighted_ols|stable|138.322567257079
    VEC|coincident|xdrip_median_slope|fresh|137.82070578932755
    VEC|coincident|xdrip_median_slope|balanced|137.64438782057726
    VEC|coincident|xdrip_median_slope|stable|137.5825141920359
    VEC|coincident|time_weighted_robust_regression|fresh|137.74059352409358
    VEC|coincident|time_weighted_robust_regression|balanced|137.60829671936384
    VEC|coincident|time_weighted_robust_regression|stable|137.56188673647603
    VEC|coincident|elastic_time_weighted_interpolation|fresh|137.88033845845433
    VEC|coincident|elastic_time_weighted_interpolation|balanced|137.7257233330149
    VEC|coincident|elastic_time_weighted_interpolation|stable|137.67174700662483
    VEC|coincident|adaptive_ensemble|fresh|137.96302622761937
    VEC|coincident|adaptive_ensemble|balanced|137.85967996669365
    VEC|coincident|adaptive_ensemble|stable|137.82348366995816
    VEC|tightFit|sane_weighted_ols|fresh|130.01
    VEC|tightFit|sane_weighted_ols|balanced|130.01
    VEC|tightFit|sane_weighted_ols|stable|130.01000000000002
    VEC|tightFit|xdrip_median_slope|fresh|130.01
    VEC|tightFit|xdrip_median_slope|balanced|130.01
    VEC|tightFit|xdrip_median_slope|stable|130.01
    VEC|tightFit|time_weighted_robust_regression|fresh|130.01000000000005
    VEC|tightFit|time_weighted_robust_regression|balanced|130.01
    VEC|tightFit|time_weighted_robust_regression|stable|130.01000000000002
    VEC|tightFit|elastic_time_weighted_interpolation|fresh|130.01
    VEC|tightFit|elastic_time_weighted_interpolation|balanced|130.01
    VEC|tightFit|elastic_time_weighted_interpolation|stable|130.01000000000002
    VEC|tightFit|adaptive_ensemble|fresh|130.01000000000002
    VEC|tightFit|adaptive_ensemble|balanced|130.01000000000002
    VEC|tightFit|adaptive_ensemble|stable|130.01000000000005
    VEC|tightCluster|sane_weighted_ols|fresh|132.50156873665648
    VEC|tightCluster|sane_weighted_ols|balanced|132.50156873665648
    VEC|tightCluster|sane_weighted_ols|stable|132.50156873665645
    VEC|tightCluster|xdrip_median_slope|fresh|132.5
    VEC|tightCluster|xdrip_median_slope|balanced|132.5
    VEC|tightCluster|xdrip_median_slope|stable|132.5
    VEC|tightCluster|time_weighted_robust_regression|fresh|132.50240593524094
    VEC|tightCluster|time_weighted_robust_regression|balanced|132.50108296719364
    VEC|tightCluster|time_weighted_robust_regression|stable|132.50061886736475
    VEC|tightCluster|elastic_time_weighted_interpolation|fresh|132.50206120314274
    VEC|tightCluster|elastic_time_weighted_interpolation|balanced|132.50162232460514
    VEC|tightCluster|elastic_time_weighted_interpolation|stable|132.5014634739349
    VEC|tightCluster|adaptive_ensemble|fresh|132.50401378554088
    VEC|tightCluster|adaptive_ensemble|balanced|132.5035367543653
    VEC|tightCluster|adaptive_ensemble|stable|132.50336750568212
    VEC|oldAnchors|sane_weighted_ols|fresh|130.84547667335968
    VEC|oldAnchors|sane_weighted_ols|balanced|131.42659945681842
    VEC|oldAnchors|sane_weighted_ols|stable|131.73920546247717
    VEC|oldAnchors|xdrip_median_slope|fresh|132.5
    VEC|oldAnchors|xdrip_median_slope|balanced|132.5
    VEC|oldAnchors|xdrip_median_slope|stable|132.5
    VEC|oldAnchors|time_weighted_robust_regression|fresh|131.01184357529598
    VEC|oldAnchors|time_weighted_robust_regression|balanced|131.73333333333335
    VEC|oldAnchors|time_weighted_robust_regression|stable|132.05036627803233
    VEC|oldAnchors|elastic_time_weighted_interpolation|fresh|132.15061037839791
    VEC|oldAnchors|elastic_time_weighted_interpolation|balanced|132.1773517547246
    VEC|oldAnchors|elastic_time_weighted_interpolation|stable|132.22198333730984
    VEC|oldAnchors|adaptive_ensemble|fresh|131.63470333761708
    VEC|oldAnchors|adaptive_ensemble|balanced|131.91413908298296
    VEC|oldAnchors|adaptive_ensemble|stable|132.0642636841389
    VEC|nearlyCoincident|sane_weighted_ols|fresh|140.00000000000003
    VEC|nearlyCoincident|sane_weighted_ols|balanced|140.00000000000003
    VEC|nearlyCoincident|sane_weighted_ols|stable|140.00000000000003
    VEC|nearlyCoincident|xdrip_median_slope|fresh|140.0
    VEC|nearlyCoincident|xdrip_median_slope|balanced|140.0
    VEC|nearlyCoincident|xdrip_median_slope|stable|140.0
    VEC|nearlyCoincident|time_weighted_robust_regression|fresh|140.0
    VEC|nearlyCoincident|time_weighted_robust_regression|balanced|140.0
    VEC|nearlyCoincident|time_weighted_robust_regression|stable|140.0
    VEC|nearlyCoincident|elastic_time_weighted_interpolation|fresh|140.0
    VEC|nearlyCoincident|elastic_time_weighted_interpolation|balanced|140.0
    VEC|nearlyCoincident|elastic_time_weighted_interpolation|stable|140.0
    VEC|nearlyCoincident|adaptive_ensemble|fresh|140.0
    VEC|nearlyCoincident|adaptive_ensemble|balanced|140.00000000000003
    VEC|nearlyCoincident|adaptive_ensemble|stable|140.0
    VEC|forkGap|sane_weighted_ols|fresh|166.9055287171229
    VEC|forkGap|sane_weighted_ols|balanced|166.9055287171229
    VEC|forkGap|sane_weighted_ols|stable|166.9055287171229
    VEC|forkGap|xdrip_median_slope|fresh|166.11111111111111
    VEC|forkGap|xdrip_median_slope|balanced|166.11111111111111
    VEC|forkGap|xdrip_median_slope|stable|166.11111111111111
    VEC|forkGap|time_weighted_robust_regression|fresh|167.39632573962575
    VEC|forkGap|time_weighted_robust_regression|balanced|167.4227851005717
    VEC|forkGap|time_weighted_robust_regression|stable|167.43206709714923
    VEC|forkGap|elastic_time_weighted_interpolation|fresh|167.00506573098778
    VEC|forkGap|elastic_time_weighted_interpolation|balanced|167.01459649366606
    VEC|forkGap|elastic_time_weighted_interpolation|stable|167.01803916503553
    VEC|forkGap|adaptive_ensemble|fresh|167.8831812106908
    VEC|forkGap|adaptive_ensemble|balanced|167.89146090904424
    VEC|forkGap|adaptive_ensemble|stable|167.89439900152163
    VEC|constantOffset|sane_weighted_ols|fresh|210.00000000000003
    VEC|constantOffset|sane_weighted_ols|balanced|210.0
    VEC|constantOffset|sane_weighted_ols|stable|210.0
    VEC|constantOffset|xdrip_median_slope|fresh|210.0
    VEC|constantOffset|xdrip_median_slope|balanced|210.0
    VEC|constantOffset|xdrip_median_slope|stable|210.0
    VEC|constantOffset|time_weighted_robust_regression|fresh|209.99999999999997
    VEC|constantOffset|time_weighted_robust_regression|balanced|209.99999999999997
    VEC|constantOffset|time_weighted_robust_regression|stable|210.00000000000003
    VEC|constantOffset|elastic_time_weighted_interpolation|fresh|209.99999999999997
    VEC|constantOffset|elastic_time_weighted_interpolation|balanced|210.0
    VEC|constantOffset|elastic_time_weighted_interpolation|stable|210.00000000000003
    VEC|constantOffset|adaptive_ensemble|fresh|210.00000000000003
    VEC|constantOffset|adaptive_ensemble|balanced|210.00000000000003
    VEC|constantOffset|adaptive_ensemble|stable|210.00000000000003
    VEC|fiveSticks|sane_weighted_ols|fresh|154.57608211887774
    VEC|fiveSticks|sane_weighted_ols|balanced|152.4040628872511
    VEC|fiveSticks|sane_weighted_ols|stable|151.29341264651907
    VEC|fiveSticks|xdrip_median_slope|fresh|150.342167721519
    VEC|fiveSticks|xdrip_median_slope|balanced|150.342167721519
    VEC|fiveSticks|xdrip_median_slope|stable|150.342167721519
    VEC|fiveSticks|time_weighted_robust_regression|fresh|154.46183781606
    VEC|fiveSticks|time_weighted_robust_regression|balanced|152.40707610239866
    VEC|fiveSticks|time_weighted_robust_regression|stable|151.47794178009815
    VEC|fiveSticks|elastic_time_weighted_interpolation|fresh|155.65317063247883
    VEC|fiveSticks|elastic_time_weighted_interpolation|balanced|153.56347628564305
    VEC|fiveSticks|elastic_time_weighted_interpolation|stable|152.37036588424445
    VEC|fiveSticks|adaptive_ensemble|fresh|154.58419422591885
    VEC|fiveSticks|adaptive_ensemble|balanced|153.055413668788
    VEC|fiveSticks|adaptive_ensemble|stable|152.2466651426619
    VEC|fourteen|sane_weighted_ols|fresh|141.29413649225944
    VEC|fourteen|sane_weighted_ols|balanced|140.81000006189225
    VEC|fourteen|sane_weighted_ols|stable|140.76266271203292
    VEC|fourteen|xdrip_median_slope|fresh|141.0
    VEC|fourteen|xdrip_median_slope|balanced|141.0
    VEC|fourteen|xdrip_median_slope|stable|141.0
    VEC|fourteen|time_weighted_robust_regression|fresh|141.1223592349413
    VEC|fourteen|time_weighted_robust_regression|balanced|140.81930059555714
    VEC|fourteen|time_weighted_robust_regression|stable|140.74765838251184
    VEC|fourteen|elastic_time_weighted_interpolation|fresh|141.28301553337084
    VEC|fourteen|elastic_time_weighted_interpolation|balanced|140.9221184318284
    VEC|fourteen|elastic_time_weighted_interpolation|stable|140.8653452088302
    VEC|fourteen|adaptive_ensemble|fresh|141.1863950980436
    VEC|fourteen|adaptive_ensemble|balanced|140.94416840878517
    VEC|fourteen|adaptive_ensemble|stable|140.90530931073707
    """
}

final class SensorReachAndLinkProblemTests: XCTestCase {
    func testOneMinuteSensorsAreMissedSoonerThanFiveMinuteOnes() {
        XCTAssertEqual(RootHomeSensorReach.thresholdMinutes(for: .sibionics2), 3)
        XCTAssertEqual(RootHomeSensorReach.thresholdMinutes(for: .Libre2), 3)
        XCTAssertEqual(RootHomeSensorReach.thresholdMinutes(for: .Libre3), 3)
        XCTAssertEqual(RootHomeSensorReach.thresholdMinutes(for: .dexcom), 11)
        XCTAssertEqual(RootHomeSensorReach.thresholdMinutes(for: nil), 11)
        XCTAssertFalse(RootHomeSensorReach.isOutOfReach(minutesSinceReading: 2.9, transmitterType: .sibionics2))
        XCTAssertTrue(RootHomeSensorReach.isOutOfReach(minutesSinceReading: 3, transmitterType: .sibionics2))
        XCTAssertFalse(RootHomeSensorReach.isOutOfReach(minutesSinceReading: 6, transmitterType: .dexcom))
        XCTAssertTrue(RootHomeSensorReach.isOutOfReach(minutesSinceReading: 11, transmitterType: .dexcom))
    }

    func testLastLinkProblemIsKeptUntilCleared() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SensorReachAndLinkProblemTests"))
        defaults.removePersistentDomain(forName: "SensorReachAndLinkProblemTests")
        let address = "AFD9F321-3746-861B-192E-F5C10FD5F853"
        XCTAssertNil(Sibionics2DeviceStatus.lastLinkProblem(for: address, userDefaults: defaults))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        Sibionics2DeviceStatus.setLastLinkProblem("Link lost", at: date, for: address, userDefaults: defaults)
        let stored = try XCTUnwrap(Sibionics2DeviceStatus.lastLinkProblem(for: address.lowercased(), userDefaults: defaults))
        XCTAssertEqual(stored.text, "Link lost")
        XCTAssertEqual(stored.date, date)
        Sibionics2DeviceStatus.setLastLinkProblem(nil, for: address, userDefaults: defaults)
        XCTAssertNil(Sibionics2DeviceStatus.lastLinkProblem(for: address, userDefaults: defaults))
    }
}

/// JugglucoNG `SibionicsConstants.Variant.GS3`.
final class SibionicsGS3Tests: XCTestCase {
    func testGS3IsItsOwnFamilyWithTheHematonixFallbackAndFifteenAndAHalfDays() throws {
        XCTAssertEqual(Sibionics1Family.resolve(protocolMode: .v120, keyGroup: .sijoy, isGS3: true), .gs3)
        XCTAssertEqual(Sibionics1Family.resolve(protocolMode: .v120, keyGroup: .sijoy), .eu)
        XCTAssertEqual(Sibionics1Family.gs3.fallbackShortCode, "YEZ1450H")
        // GS3_EXPECTED_LIFETIME_MS = 14 days + 36 hours.
        XCTAssertEqual(Sibionics1SensorProfile.gs3Life, 1_339_200, accuracy: 0.001)
        XCTAssertEqual(Sibionics1SensorProfile.gs3LifeInDays, 15.5, accuracy: 1e-9)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SibionicsGS3Tests"))
        defaults.removePersistentDomain(forName: "SibionicsGS3Tests")
        let address = "11111111-2222-3333-4444-555555555555"
        XCTAssertFalse(Sibionics2Configuration.isGS3(for: address, userDefaults: defaults))
        Sibionics2Configuration.setGS3(true, for: address, userDefaults: defaults)
        XCTAssertTrue(Sibionics2Configuration.isGS3(for: address, userDefaults: defaults))
        XCTAssertEqual(Sibionics2Configuration.protocolMode(for: address, userDefaults: defaults), .v120)
        XCTAssertEqual(Sibionics2Configuration.sibionics1Family(for: address, userDefaults: defaults), .gs3)
        Sibionics2Configuration.setGS3(false, for: address, userDefaults: defaults)
        XCTAssertNil(Sibionics2Configuration.protocolMode(for: address, userDefaults: defaults))
        defaults.removePersistentDomain(forName: "SibionicsGS3Tests")
    }
}

/// JugglucoNG `SibionicsSampleJournal` record layout; bytes and CRC-32 from a Python port
/// (`struct.pack('>IIIqfffI', ...)`, `zlib.crc32`).
final class SibionicsSourceJournalTests: XCTestCase {
    private let sample = SibionicsSourceJournal.Sample(index: 42, timestampMs: 1_800_000_000_000, rawMmol: 7.5,
                                                       temperatureC: 34.25, impedance: 1200, variantId: 2)

    private func hex(_ string: String) -> Data {
        Data(stride(from: 0, to: string.count, by: 2).map {
            UInt8(string[string.index(string.startIndex, offsetBy: $0)..<string.index(string.startIndex, offsetBy: $0 + 2)], radix: 16)!
        })
    }

    func testRecordMatchesJugglucoNGBytes() {
        XCTAssertEqual(SibionicsSourceJournal.crc32(Array("123456789".utf8)), 0xCBF4_3926)
        let expected = hex("534a5231000000010000002a000001a3185c500040f00000420900004496000000000002" + "341c31c1")
        XCTAssertEqual(SibionicsSourceJournal.encode(sample), expected)
        XCTAssertEqual(SibionicsSourceJournal.decode(expected), [sample])
    }

    func testDecodingStopsAtADamagedRecordAndLaterRecordsWin() {
        let changed = SibionicsSourceJournal.Sample(index: 42, timestampMs: 1_800_000_000_000, rawMmol: 7.6,
                                                    temperatureC: 34.25, impedance: 1200, variantId: 2)
        var data = SibionicsSourceJournal.encode(sample) + SibionicsSourceJournal.encode(changed)
        XCTAssertEqual(SibionicsSourceJournal.decode(data), [changed])
        data.append(Data(repeating: 0, count: 39))
        XCTAssertEqual(SibionicsSourceJournal.decode(data), [changed])
        var damaged = SibionicsSourceJournal.encode(sample)
        damaged[10] ^= 0xFF
        XCTAssertTrue(SibionicsSourceJournal.decode(damaged).isEmpty)
    }

    func testChangesKeepTheFirstTimeAndSkipRepeats() {
        let later = SibionicsSourceJournal.Sample(index: 42, timestampMs: 1_800_000_060_000, rawMmol: 7.5,
                                                  temperatureC: 34.25, impedance: 1200, variantId: 2)
        XCTAssertTrue(SibionicsSourceJournal.changes([later], existing: [42: sample]).isEmpty)
        let other = SibionicsSourceJournal.Sample(index: 42, timestampMs: 1_800_000_060_000, rawMmol: 8,
                                                  temperatureC: 34.25, impedance: 1200, variantId: 2)
        XCTAssertEqual(SibionicsSourceJournal.changes([other], existing: [42: sample]).map(\.timestampMs), [1_800_000_000_000])
    }

    func testContiguousRunStopsAtTheFirstGap() {
        func at(_ index: Int) -> SibionicsSourceJournal.Sample {
            SibionicsSourceJournal.Sample(index: index, timestampMs: 1_800_000_000_000 + Int64(index) * 60_000, rawMmol: 7,
                                          temperatureC: 34, impedance: 1000, variantId: 2)
        }
        XCTAssertEqual(SibionicsSourceJournal.contiguousRun([at(3), at(1), at(2), at(5)]).map(\.index), [1, 2, 3])
        let reading = SibionicsSourceJournal.reading(from: at(2))
        XCTAssertEqual(reading.index, 2)
        XCTAssertEqual(reading.eventTime, Date(timeIntervalSince1970: 1_800_000_120))
        XCTAssertEqual(reading.reindex, 1)
    }
}
