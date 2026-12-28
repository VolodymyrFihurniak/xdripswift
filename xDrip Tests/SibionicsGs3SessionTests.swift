//
//  SibionicsGs3SessionTests.swift
//  xdripTests
//
//  The GS3 China handshake, record values and record times. Expected values come from Glucy's own tests and from
//  `tools/sibionics_gs3_reference/run.py`, which runs Glucy's unchanged Kotlin on the JVM. Nothing here talks to a
//  real sensor and the driver was never tried on one.
//

import XCTest
@testable import xdrip

private let minute: Int64 = 60_000
/// The phone time of the page scenarios (milliseconds since 1970).
private let pageTime: Int64 = 1_800_000_000_000

private func isClose(_ value: Double?, _ expected: Double, file: StaticString = #filePath, line: UInt = #line) {
    guard let value else {
        XCTFail("no value, expected \(expected)", file: file, line: line)
        return
    }
    XCTAssertEqual(value, expected, accuracy: 0.001, file: file, line: line)
}

// MARK: - handshake and streaming

final class SibionicsGs3SessionTests: XCTestCase {

    private typealias Frames = SibionicsGs3TestFrames

    private let mac = SibionicsGs3TestFrames.bytes("11 22 33 44 55 66")
    private var now = Date(timeIntervalSince1970: 1_700_000_000)
    private var nowSeconds: Int64 { Int64(now.timeIntervalSince1970) }

    private func makeSession(cursor: Int = 0) -> SibionicsGs3Session {
        SibionicsGs3Session(mac: mac, initialCursor: cursor) { [unowned self] in self.now }
    }

    /// The sensor's reply, encrypted the way the session currently talks.
    private func reply(_ session: SibionicsGs3Session, _ plain: [UInt8]) -> [UInt8] {
        SibionicsGs3Protocol.applyCipher(session.cipher, mac: mac, input: plain)!
    }

    private func ack(_ command: UInt8, result: UInt8 = 0, argument: UInt8 = 0) -> [UInt8] {
        SibionicsGs3Protocol.frame(command, [result, argument])
    }

    private func sysInfo(_ subtype: UInt8, _ payload: [UInt8] = [0]) -> [UInt8] {
        SibionicsGs3Protocol.frame(0xF0, [subtype] + payload)
    }

    private func clockPayload(activation: Int64, lastIndex: Int = 0) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        out[2] = UInt8(activation & 0xFF)
        out[3] = UInt8((activation >> 8) & 0xFF)
        out[4] = UInt8((activation >> 16) & 0xFF)
        out[5] = UInt8((activation >> 24) & 0xFF)
        out[14] = UInt8(lastIndex & 0xFF)
        out[15] = UInt8((lastIndex >> 8) & 0xFF)
        return out
    }

    private func sends(_ actions: [SibionicsGs3Session.Action]) -> [SibionicsGs3Session.Request] {
        actions.compactMap { action in
            if case let .send(request) = action { return request }
            return nil
        }
    }

    private func onlySend(_ actions: [SibionicsGs3Session.Action], file: StaticString = #filePath, line: UInt = #line) throws -> SibionicsGs3Session.Request {
        XCTAssertEqual(sends(actions).count, 1, file: file, line: line)
        return try XCTUnwrap(sends(actions).first, file: file, line: line)
    }

    private func pages(_ actions: [SibionicsGs3Session.Action]) -> [SibionicsGs3Protocol.GlucosePage] {
        actions.compactMap { action in
            if case let .page(page) = action { return page }
            return nil
        }
    }

    private func failures(_ actions: [SibionicsGs3Session.Action]) -> [SibionicsGs3Session.Failure] {
        actions.compactMap { action in
            if case let .failed(failure, _) = action { return failure }
            return nil
        }
    }

    private func page(_ command: UInt8, start: Int, trailer: Int = 0, values: [Int]) -> [UInt8] {
        Frames.referencePage(command: command, start: start, trailer: trailer, glucoseX10: values)
    }

    func testV3HandshakeSkipsBindInForAnActivatedSensorAndAsksFromTheCursor() throws {
        let session = makeSession(cursor: 41)
        let auth = try onlySend(session.start())
        XCTAssertEqual(session.state, .waitingAuth)
        XCTAssertEqual(session.cipher, .registeredV3)
        XCTAssertEqual(auth.plain, SibionicsGs3Protocol.buildAuthV3(mac: mac))
        XCTAssertEqual(auth.wire, SibionicsGs3Protocol.aesOFB(key: SibionicsGs3Protocol.authKey, iv: mac + [UInt8](repeating: 0, count: 10), input: auth.plain))

        // hardware reply: Ack(cmd=0xE2, result=1, arg=0)
        let sysInfo3 = try onlySend(session.onNotification(reply(session, ack(0xE2, result: 1))))
        XCTAssertEqual(session.state, .waitingSysInfo3)
        XCTAssertEqual(sysInfo3.plain, Frames.bytes("03 F0 03 0A"))

        // already activated: no BindIn, straight to SysInfo(15)
        let sysInfo15 = try onlySend(session.onNotification(reply(session, sysInfo(3, clockPayload(activation: 1_700_000_000, lastIndex: 41)))))
        XCTAssertEqual(session.state, .waitingSysInfo15)
        XCTAssertEqual(sysInfo15.plain, Frames.bytes("03 F0 0F FE"))
        XCTAssertEqual(session.clock?.activationTimeSeconds, 1_700_000_000)
        XCTAssertEqual(session.clock?.lastIndex, 41)

        let getData = try onlySend(session.onNotification(reply(session, sysInfo(15))))
        XCTAssertEqual(session.state, .streaming)
        XCTAssertEqual(getData.plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 42))
        XCTAssertTrue(session.isV3)
    }

    func testBindInIsSentOnlyWhenTheClockProvesAFactoryNewSensor() throws {
        let session = makeSession()
        _ = session.start()
        _ = session.onNotification(reply(session, ack(0xE2, result: 1)))

        let bindIn = try onlySend(session.onNotification(reply(session, sysInfo(3, clockPayload(activation: 0)))))
        XCTAssertEqual(session.state, .waitingBindIn)
        XCTAssertEqual(bindIn.plain, SibionicsGs3Protocol.buildBindIn(unixSeconds: nowSeconds))

        // the BindIn ACK repeats 0x35 in its 10 byte form with result 1
        let bindAck = SibionicsGs3Protocol.frame(0x35, Frames.bytes("01 00 44 33 22 11 3C"))
        let sysInfo15 = try onlySend(session.onNotification(reply(session, bindAck)))
        XCTAssertEqual(session.state, .waitingSysInfo15)
        XCTAssertEqual(sysInfo15.plain, Frames.bytes("03 F0 0F FE"))
    }

    func testTheOtherBindInAckIsAcceptedAndResultZeroFails() {
        let accepted = makeSession()
        _ = accepted.start()
        _ = accepted.onNotification(reply(accepted, ack(0xE2, result: 1)))
        _ = accepted.onNotification(reply(accepted, sysInfo(3, clockPayload(activation: 0))))
        _ = accepted.onNotification(reply(accepted, ack(0x38, result: 1)))
        XCTAssertEqual(accepted.state, .waitingSysInfo15)

        let rejected = makeSession()
        _ = rejected.start()
        _ = rejected.onNotification(reply(rejected, ack(0xE2, result: 1)))
        _ = rejected.onNotification(reply(rejected, sysInfo(3, clockPayload(activation: 0))))
        let actions = rejected.onNotification(reply(rejected, ack(0x35, result: 0, argument: 2)))
        XCTAssertEqual(rejected.state, .failed)
        XCTAssertEqual(failures(actions), [.bindRejected])
    }

    func testMissingOrRejectedClockAttachesReadOnlyWithoutBindIn() throws {
        let timedOut = makeSession()
        _ = timedOut.start()
        _ = timedOut.onNotification(reply(timedOut, ack(0xE2, result: 1)))
        XCTAssertEqual(timedOut.state, .waitingSysInfo3)
        XCTAssertEqual(try onlySend(timedOut.onStepTimeout()).plain, Frames.bytes("03 F0 0F FE"))
        XCTAssertEqual(timedOut.state, .waitingSysInfo15)

        let rejected = makeSession()
        _ = rejected.start()
        _ = rejected.onNotification(reply(rejected, ack(0xE2, result: 1)))
        XCTAssertEqual(try onlySend(rejected.onNotification(reply(rejected, ack(0x00)))).plain, Frames.bytes("03 F0 0F FE"))
        XCTAssertEqual(rejected.state, .waitingSysInfo15)

        let short = makeSession()
        _ = short.start()
        _ = short.onNotification(reply(short, ack(0xE2, result: 1)))
        XCTAssertEqual(try onlySend(short.onNotification(reply(short, sysInfo(3, [0, 0])))).plain, Frames.bytes("03 F0 0F FE"))
        XCTAssertEqual(short.state, .waitingSysInfo15)
    }

    func testAuthFallsBackToPlainThenToV2UnderRc4ThenFails() throws {
        let session = makeSession()
        _ = session.start()
        XCTAssertEqual(session.authAttempt, .v3Registered)

        let plain = try onlySend(session.onStepTimeout())
        XCTAssertEqual(session.authAttempt, .v3Plain)
        XCTAssertEqual(session.cipher, .plain)
        XCTAssertEqual(plain.wire, SibionicsGs3Protocol.buildAuthV3(mac: mac))

        let v2 = try onlySend(session.onStepTimeout())
        XCTAssertEqual(session.authAttempt, .v2RC4)
        XCTAssertFalse(session.isV3)
        XCTAssertEqual(session.cipher, .rc4)
        XCTAssertEqual(v2.wire, [UInt8](Sibionics2ProtocolCodec().encrypt(Data(SibionicsGs3Protocol.buildAuthV2(mac: mac)))))

        XCTAssertEqual(failures(session.onStepTimeout()), [.authRejected])
        XCTAssertEqual(session.state, .failed)
    }

    func testAnUnexpectedOrRefusedReplyCountsAsNotAccepted() {
        let session = makeSession()
        _ = session.start()
        // V3 auth refused
        _ = session.onNotification(reply(session, ack(0xE2, result: 0, argument: 2)))
        XCTAssertEqual(session.authAttempt, .v3Plain)
        // the generic error ACK (cmd 0, result 0) seen on hardware
        _ = session.onNotification(ack(0x00))
        XCTAssertEqual(session.authAttempt, .v2RC4)
        let actions = session.onNotification(reply(session, ack(0x00)))
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(failures(actions), [.authRejected])
    }

    func testAV3SensorThatAnswersInPlainIsTalkedToInPlain() throws {
        let session = makeSession()
        _ = session.start()
        _ = session.onStepTimeout()
        let sysInfo3 = try onlySend(session.onNotification(ack(0xE2, result: 1)))
        XCTAssertEqual(session.state, .waitingSysInfo3)
        XCTAssertEqual(session.cipher, .plain)
        XCTAssertEqual(sysInfo3.wire, sysInfo3.plain)

        // a delayed reply to the first, ciphered, attempt switches the session back
        let delayed = makeSession()
        _ = delayed.start()
        _ = delayed.onStepTimeout()
        XCTAssertEqual(delayed.cipher, .plain)
        let ciphered = SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: ack(0xE2, result: 1))!
        let next = try onlySend(delayed.onNotification(ciphered))
        XCTAssertEqual(delayed.cipher, .registeredV3)
        XCTAssertEqual(next.wire, SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: next.plain))
    }

    func testV2HandshakeRunsIdBindSystemInfoActivateAndTime() throws {
        let session = makeSession()
        _ = session.start()
        _ = session.onStepTimeout()
        _ = session.onStepTimeout()
        XCTAssertEqual(session.authAttempt, .v2RC4)

        let idBind = try onlySend(session.onNotification(reply(session, ack(0x01))))
        XCTAssertEqual(session.state, .waitingIdBind)
        XCTAssertEqual(idBind.plain, SibionicsGs3Protocol.buildIdBind(sequence: 1))

        // any result other than 0 or 2 is retried once with sequence 2
        let retry = try onlySend(session.onNotification(reply(session, ack(0x13, result: 1))))
        XCTAssertEqual(retry.plain, SibionicsGs3Protocol.buildIdBind(sequence: 2))
        XCTAssertEqual(session.state, .waitingIdBind)

        XCTAssertEqual(try onlySend(session.onNotification(reply(session, ack(0x13)))).plain, Frames.bytes("03 F0 01 0C"))
        XCTAssertEqual(session.state, .waitingSysInfo1)
        XCTAssertEqual(try onlySend(session.onNotification(reply(session, sysInfo(1)))).plain, Frames.bytes("03 F0 07 06"))
        XCTAssertEqual(session.state, .waitingSysInfo7)
        XCTAssertEqual(
            try onlySend(session.onNotification(reply(session, sysInfo(7)))).plain,
            SibionicsGs3Protocol.buildActivate(unixSeconds: nowSeconds)
        )
        XCTAssertEqual(session.state, .waitingActivate)
        XCTAssertEqual(
            try onlySend(session.onNotification(reply(session, ack(0x0F)))).plain,
            SibionicsGs3Protocol.buildTime(unixSeconds: nowSeconds)
        )
        XCTAssertEqual(session.state, .waitingTime)
        let getData = try onlySend(session.onNotification(reply(session, ack(0x03))))
        XCTAssertEqual(session.state, .streaming)
        XCTAssertEqual(getData.plain, SibionicsGs3Protocol.buildGetDataV2(startIndex: 1))
        XCTAssertEqual(getData.wire, [UInt8](Sibionics2ProtocolCodec().encrypt(Data(getData.plain))))

        // a live page at 5 while nothing is stored does not skip 1...4
        let live = try XCTUnwrap(pages(session.onNotification(reply(session, page(0x32, start: 5, values: [64])))).first)
        XCTAssertEqual(live.records.first?.glucoseX10, 64)
        XCTAssertEqual(session.cursor, 0)
        XCTAssertTrue(session.storePage(live) { _ in true })
        XCTAssertEqual(session.cursor, 0)

        // a live page at 1, the next index to ask for, moves the cursor
        let contiguous = try XCTUnwrap(pages(session.onNotification(reply(session, page(0x32, start: 1, values: [62])))).first)
        XCTAssertTrue(session.storePage(contiguous) { _ in true })
        XCTAssertEqual(session.cursor, 1)
    }

    private func toIdBind(_ session: SibionicsGs3Session) {
        _ = session.start()
        _ = session.onStepTimeout()
        _ = session.onStepTimeout()
        _ = session.onNotification(reply(session, ack(0x01)))
    }

    func testIdBindResultTwoMeansAnotherAccount() {
        let session = makeSession()
        toIdBind(session)
        let actions = session.onNotification(reply(session, ack(0x13, result: 2)))
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(failures(actions), [.boundToAnotherAccount])
    }

    func testIdBindRefusedTwiceFails() {
        let session = makeSession()
        toIdBind(session)
        _ = session.onNotification(reply(session, ack(0x13, result: 3)))
        let actions = session.onNotification(reply(session, ack(0x13, result: 3)))
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(failures(actions), [.bindRejected])
    }

    private func streamingV3(cursor: Int = 0) -> SibionicsGs3Session {
        let session = makeSession(cursor: cursor)
        _ = session.start()
        _ = session.onNotification(reply(session, ack(0xE2, result: 1)))
        _ = session.onNotification(reply(session, sysInfo(3, clockPayload(activation: 1_700_000_000))))
        _ = session.onNotification(reply(session, sysInfo(15)))
        XCTAssertEqual(session.state, .streaming)
        return session
    }

    /// The page the session reports for this notification.
    private func received(_ session: SibionicsGs3Session, _ command: UInt8, start: Int, trailer: Int = 0, values: [Int]) throws -> SibionicsGs3Protocol.GlucosePage {
        try XCTUnwrap(pages(session.onNotification(reply(session, page(command, start: start, trailer: trailer, values: values)))).first)
    }

    func testStoredPagesMoveTheCursorToTheirLastIndexAndNeverBack() throws {
        let session = streamingV3(cursor: 10)
        XCTAssertTrue(session.storePage(try received(session, 0x39, start: 20, values: [50, 51])) { _ in true })
        XCTAssertEqual(session.cursor, 21)
        XCTAssertTrue(session.storePage(try received(session, 0x39, start: 12, trailer: 9, values: [50])) { _ in true })
        XCTAssertEqual(session.cursor, 21)
        // an empty page carries no index to resume from and is not written
        XCTAssertTrue(session.storePage(try received(session, 0x39, start: 90, values: [])) { _ in
            XCTFail("empty page must not write")
            return false
        })
        XCTAssertEqual(session.cursor, 21)
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 22))
    }

    func testTheLastHistoryPageLeavesTheLivePagesContiguous() throws {
        // hardware trace of the reference: 0x39 start=705 count=3, then live 708 and 709
        let session = streamingV3(cursor: 697)
        XCTAssertTrue(session.storePage(try received(session, 0x39, start: 705, values: [57, 61, 65])) { next in next == 707 })
        XCTAssertEqual(session.cursor, 707)
        XCTAssertTrue(session.storePage(try received(session, 0x32, start: 708, values: [64])) { next in next == 708 })
        XCTAssertEqual(session.cursor, 708)
        XCTAssertTrue(session.storePage(try received(session, 0x32, start: 709, values: [63])) { next in next == 709 })
        XCTAssertEqual(session.cursor, 709)
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 710))
    }

    func testALivePageDuringBackfillDoesNotMoveTheCursor() throws {
        let session = streamingV3(cursor: 10)
        XCTAssertTrue(session.storePage(try received(session, 0x32, start: 50, values: [65])) { next in next == 10 })
        XCTAssertEqual(session.cursor, 10)
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 11))

        XCTAssertTrue(session.storePage(try received(session, 0x39, start: 50, values: [65])) { next in next == 50 })
        XCTAssertEqual(session.cursor, 50)

        XCTAssertTrue(session.storePage(try received(session, 0x32, start: 51, values: [66])) { next in next == 51 })
        XCTAssertEqual(session.cursor, 51)
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 52))
    }

    func testFailedStorageAsksForThePageAgain() throws {
        let session = streamingV3(cursor: 10)
        let page = try received(session, 0x39, start: 20, values: [50, 51])
        XCTAssertFalse(session.storePage(page) { next in
            XCTAssertEqual(next, 21)
            XCTAssertEqual(session.cursor, 10)
            return false
        })
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 11))
        XCTAssertTrue(session.storePage(page) { _ in true })
        XCTAssertEqual(try onlySend([try XCTUnwrap(session.requestNextPage())]).plain, SibionicsGs3Protocol.buildGetDataV3(startIndex: 22))
    }

    func testTheNextPageIsOnlyAskedForWhileStreaming() {
        let session = makeSession()
        XCTAssertNil(session.requestNextPage())
        _ = session.start()
        XCTAssertNil(session.requestNextPage())
    }

    func testDataAcksAndStrayFramesDoNotDisturbStreaming() {
        let session = streamingV3()
        let accepted = session.onNotification(reply(session, ack(0x39, result: 1)))
        XCTAssertEqual(session.state, .streaming)
        XCTAssertTrue(sends(accepted).isEmpty)
        let refused = session.onNotification(reply(session, ack(0x39, result: 0, argument: 5)))
        XCTAssertEqual(session.state, .streaming)
        XCTAssertTrue(sends(refused).isEmpty)
        XCTAssertTrue(session.onStepTimeout().isEmpty)
    }

    func testAPageSplitOverSmallNotificationsIsPutTogether() throws {
        let session = streamingV3()
        let wire = reply(session, page(0x39, start: 3, values: [55, 56, 57]))
        XCTAssertEqual(wire.count, 56)
        XCTAssertTrue(pages(session.onNotification(Array(wire[0 ..< 20]))).isEmpty)
        XCTAssertTrue(pages(session.onNotification(Array(wire[20 ..< 40]))).isEmpty)
        let page = try XCTUnwrap(pages(session.onNotification(Array(wire[40...]))).first)
        XCTAssertEqual(page.records.map(\.glucoseX10), [55, 56, 57])
    }

    func testAnOldFragmentIsDropped() throws {
        let session = streamingV3()
        _ = session.onNotification(Array(reply(session, page(0x39, start: 3, values: [55, 56])).prefix(20)))
        now += 5
        let whole = reply(session, page(0x39, start: 4, values: [60]))
        XCTAssertTrue(pages(session.onNotification(Array(whole.prefix(20)))).isEmpty)
        let done = try XCTUnwrap(pages(session.onNotification(Array(whole.dropFirst(20)))).first)
        XCTAssertEqual(done.startIndex, 4)
    }

    func testAPageBeforeAuthIsNotTakenAsTheAnswer() {
        let session = makeSession()
        _ = session.start()
        _ = session.onNotification(reply(session, page(0x32, start: 1, values: [50])))
        XCTAssertEqual(session.authAttempt, .v3Registered)
        XCTAssertEqual(session.state, .waitingAuth)
    }

    func testOnlyAuthFramesAreMarkedAsCarryingTheSessionKey() throws {
        let session = makeSession()
        XCTAssertTrue(try onlySend(session.start()).sensitive)
        XCTAssertTrue(try onlySend(session.onStepTimeout()).sensitive)
        XCTAssertTrue(try onlySend(session.onStepTimeout()).sensitive)
        XCTAssertFalse(try onlySend(session.onNotification(reply(session, ack(0x01)))).sensitive)

        let v3 = makeSession()
        _ = v3.start()
        XCTAssertFalse(try onlySend(v3.onNotification(reply(v3, ack(0xE2, result: 1)))).sensitive)
    }

    func testEveryRequestCountsAndIgnoredFramesDoNot() {
        let session = makeSession()
        toIdBind(session)
        let count = session.sendCount
        _ = session.onNotification(reply(session, sysInfo(9)))
        XCTAssertEqual(session.sendCount, count)
        XCTAssertEqual(session.state, .waitingIdBind)
        // the sequence 2 retry stays in the same state but is a new attempt
        _ = session.onNotification(reply(session, ack(0x13, result: 1)))
        XCTAssertEqual(session.state, .waitingIdBind)
        XCTAssertEqual(session.sendCount, count + 1)
    }

    func testSilenceAfterAuthFailsTheConnection() {
        let session = makeSession()
        _ = session.start()
        _ = session.onNotification(reply(session, ack(0xE2, result: 1)))
        // no clock: read only; no SysInfo(15) answer either: the connection fails
        _ = session.onStepTimeout()
        XCTAssertEqual(session.state, .waitingSysInfo15)
        XCTAssertEqual(failures(session.onStepTimeout()), [.noReply])
        XCTAssertEqual(session.state, .failed)
    }
}

// MARK: - which value of a record counts

final class SibionicsGs3StoragePolicyTests: XCTestCase {

    private typealias Frames = SibionicsGs3TestFrames

    private func record(_ index: Int, current: Int = 118, display: Int = 0xFF01, deliveryState: Int = 1, presentCState: Int = 0) -> SibionicsGs3Protocol.Record {
        SibionicsGs3Protocol.Record(
            index: index,
            glucoseX10: current,
            trend: .stable,
            ageRecords: 0,
            raw: Frames.record(current: current, display: display, deliveryState: deliveryState, presentCState: presentCState)
        )
    }

    private func mgdl(_ tenths: Int) -> Double {
        Double(tenths) / 10 * 18
    }

    func testWarmUpRecordsAreDecidedInvalidAndMoveTheWatermark() {
        let policy = SibionicsGs3StoragePolicy()
        XCTAssertTrue(policy.evaluate((1 ... 3).map { record($0, deliveryState: 2) }).decisions.isEmpty)
        XCTAssertEqual(policy.watermark, 3)
    }

    func testMinutesBeforeTheFirstValueOfTheSensorOnlyHaveTheCurrent() {
        let policy = SibionicsGs3StoragePolicy()
        let decisions = policy.evaluate([record(1), record(2)]).decisions
        XCTAssertEqual(decisions.map(\.index), [1, 2])
        XCTAssertNil(decisions.first?.autoMgdl)
        isClose(decisions.first?.rawMgdl, mgdl(118))
        policy.commitStored(decisions)
        XCTAssertEqual(policy.watermark, 2)
    }

    func testBackfillAfterALivePageKeepsEarlierMinutesUncorrected() {
        let policy = SibionicsGs3StoragePolicy()
        let live = policy.evaluate([record(60, current: 120, display: 115)]).decisions
        isClose(live.first?.autoMgdl, mgdl(115))
        isClose(live.first?.rawMgdl, mgdl(120))
        // the correction at 60 lies in their future and must never reach back
        let mid = policy.evaluate([record(55, current: 121)]).decisions
        XCTAssertNil(mid.first?.autoMgdl)
        isClose(mid.first?.rawMgdl, mgdl(121))
        let early = policy.evaluate([record(20, current: 119, display: 114)]).decisions
        isClose(early.first?.autoMgdl, mgdl(114))
        isClose(early.first?.rawMgdl, mgdl(119))
    }

    func testTheCorrectionIsCarriedBetweenValuesOfTheSensor() {
        let policy = SibionicsGs3StoragePolicy()
        let decisions = policy.evaluate([
            record(60, current: 110, display: 100), // correction -10
            record(61, current: 112),
            record(62, current: 108),
            record(65, current: 120, display: 105), // correction -15
            record(66, current: 118)
        ]).decisions
        XCTAssertEqual(decisions.map(\.index), [60, 61, 62, 65, 66])
        for (decision, expected) in zip(decisions, [100, 102, 98, 105, 103]) {
            isClose(decision.autoMgdl, mgdl(expected))
        }
        isClose(decisions[1].rawMgdl, mgdl(112))
    }

    func testBackfillUsesTheCorrectionAtOrBeforeTheRecord() {
        let policy = SibionicsGs3StoragePolicy()
        let decisions = policy.evaluate([
            record(47, current: 120),
            record(48, current: 100, display: 90),
            record(49, current: 115)
        ]).decisions
        XCTAssertNil(decisions[0].autoMgdl)
        isClose(decisions[1].autoMgdl, mgdl(90))
        isClose(decisions[2].autoMgdl, mgdl(105))
    }

    func testASavedCorrectionIsOnlyUsedWithinFifteenRecords() {
        let policy = SibionicsGs3StoragePolicy(seededAnchors: [75: -7])
        isClose(policy.evaluate([record(80, current: 120)]).decisions.first?.autoMgdl, mgdl(113))
        let stale = policy.evaluate([record(91, current: 120)]).decisions
        XCTAssertNil(stale.first?.autoMgdl)
        isClose(stale.first?.rawMgdl, mgdl(120))
    }

    func testTheCorrectionAgesOut() {
        let policy = SibionicsGs3StoragePolicy()
        _ = policy.evaluate([record(60, current: 110, display: 100)])
        isClose(policy.evaluate([record(75, current: 112)]).decisions.first?.autoMgdl, mgdl(102))
        let beyond = policy.evaluate([record(76, current: 112)]).decisions
        XCTAssertNil(beyond.first?.autoMgdl)
        isClose(beyond.first?.rawMgdl, mgdl(112))
    }

    func testAnOlderBackfillCorrectionDoesNotBecomeTheSavedOne() {
        let policy = SibionicsGs3StoragePolicy(seededAnchors: [100: -3])
        _ = policy.evaluate([record(50, current: 100, display: 90)])
        XCTAssertTrue(policy.anchorsChanged)
        XCTAssertEqual(policy.anchorsSnapshot(), [50: -10, 100: -3])
        XCTAssertNil(policy.persistableAnchor())
    }

    func testOnlyPlausibleValuesCount() {
        let policy = SibionicsGs3StoragePolicy()
        let atCeiling = policy.evaluate([record(1, current: 300, display: 300)]).decisions
        XCTAssertEqual(atCeiling.count, 1)
        isClose(atCeiling.first?.autoMgdl, mgdl(300))
        XCTAssertTrue(policy.evaluate([record(2, current: 301, display: 301)]).decisions.isEmpty)
        // the invalid 2 waits behind the uncommitted 1
        XCTAssertEqual(policy.watermark, 0)
        policy.commitStored(atCeiling)
        XCTAssertEqual(policy.watermark, 2)
    }

    func testThePresentFlagBlocksBothValues() {
        let policy = SibionicsGs3StoragePolicy()
        XCTAssertTrue(policy.evaluate([record(1, current: 120, display: 115, presentCState: 1)]).decisions.isEmpty)
        XCTAssertEqual(policy.watermark, 1)
    }

    func testTheDeliveryStateBlocksTheCurrentButNotTheSensorsValue() {
        let policy = SibionicsGs3StoragePolicy()
        let decisions = policy.evaluate([record(1, current: 120, display: 115, deliveryState: 2)]).decisions
        XCTAssertNil(decisions.first?.rawMgdl)
        isClose(decisions.first?.autoMgdl, mgdl(115))
        XCTAssertEqual(policy.watermark, 0)
        policy.commitStored(decisions)
        XCTAssertEqual(policy.watermark, 1)
    }

    func testAGapHoldsTheWatermarkUntilItIsFilled() {
        let policy = SibionicsGs3StoragePolicy()
        let second = policy.evaluate([record(2, current: 120, display: 115)]).decisions
        policy.commitStored(second)
        XCTAssertEqual(policy.watermark, 0)
        policy.commitStored(policy.evaluate([record(1, current: 119, display: 115)]).decisions)
        XCTAssertEqual(policy.watermark, 2)
    }

    /// A record of a sensor that gives its own value every fifth minute.
    private func steadyRecord(_ index: Int) -> SibionicsGs3Protocol.Record {
        let current = currentOf(index)
        return record(index, current: current, display: index % 5 == 0 ? current + correction(index) : 0xFF01)
    }

    private func currentOf(_ index: Int) -> Int { 110 + ((index * 7) % 13) - (index / 10) }
    private func correction(_ index: Int) -> Int { -(5 + index / 10) }

    private func deliver(_ policy: SibionicsGs3StoragePolicy, _ batches: [[Int]]) -> [Int: Double?] {
        var values = [Int: Double?]()
        for batch in batches {
            let result = policy.evaluate(batch.map(steadyRecord))
            policy.commitStored(result.decisions)
            policy.commitStored(result.revisions)
            for decision in result.decisions + result.revisions {
                values[decision.index] = decision.autoMgdl
            }
        }
        return values
    }

    func testAnyDeliveryOrderAndARestartGiveTheSameValues() throws {
        let chronological = deliver(SibionicsGs3StoragePolicy(), [Array(1 ... 10), Array(11 ... 20), Array(21 ... 30)])
        let shuffled = deliver(SibionicsGs3StoragePolicy(), [Array(18 ... 30), Array(1 ... 17)])
        XCTAssertEqual(chronological, shuffled)

        let firstHalf = SibionicsGs3StoragePolicy()
        let firstValues = deliver(firstHalf, [Array(1 ... 10), Array(11 ... 20)])
        let restarted = SibionicsGs3StoragePolicy(
            initialWatermark: firstHalf.watermark,
            seededAnchors: firstHalf.persistableAnchor().map { [$0.index: $0.delta] } ?? [:],
            seededPendingRevisions: firstHalf.pendingRevisions
        )
        let secondValues = deliver(restarted, [Array(21 ... 30)])
        XCTAssertEqual(chronological, firstValues.merging(secondValues) { _, new in new })

        XCTAssertEqual(chronological[1], Double?.none)
        isClose(chronological[21] ?? nil, mgdl(currentOf(21) + correction(20)))
        isClose(shuffled[29] ?? nil, mgdl(currentOf(29) + correction(25)))
    }

    func testAFailedCorrectionStaysPendingAcrossReconnectAndRestart() throws {
        let policy = SibionicsGs3StoragePolicy(initialWatermark: 49)
        policy.commitStored(policy.evaluate([record(51, current: 120), record(52, current: 121)]).decisions)
        // index 50 is missing, so the watermark stays
        XCTAssertEqual(policy.watermark, 49)
        let late = policy.evaluate([record(50, current: 100, display: 90)])
        XCTAssertEqual(late.revisions.map(\.index), [51, 52])
        XCTAssertEqual(policy.pendingRevisionDecisions().map(\.index), [51, 52])

        let restarted = SibionicsGs3StoragePolicy(
            initialWatermark: policy.watermark,
            seededAnchors: policy.persistableAnchor().map { [$0.index: $0.delta] } ?? [:],
            seededPendingRevisions: policy.pendingRevisions
        )
        let retry = restarted.pendingRevisionDecisions()
        XCTAssertEqual(retry.map(\.index), [51, 52])
        isClose(retry.first?.autoMgdl, mgdl(110))
        let again = restarted.evaluate([record(50, current: 100, display: 90)])
        restarted.commitStored(again.decisions + restarted.pendingRevisionDecisions())
        XCTAssertTrue(restarted.pendingRevisionDecisions().isEmpty)
        XCTAssertEqual(restarted.watermark, 52)
    }

    func testTheWatermarkStopsAtAPendingCorrection() {
        let policy = SibionicsGs3StoragePolicy(initialWatermark: 49)
        policy.commitStored(policy.evaluate([record(51, current: 120), record(52, current: 121)]).decisions)
        let second = policy.evaluate([record(50, current: 100, display: 90)])
        XCTAssertEqual(second.revisions.map(\.index), [51, 52])
        let third = policy.evaluate([record(53, current: 122)])
        policy.commitStored(second.decisions + third.decisions)
        XCTAssertEqual(policy.watermark, 50)
        policy.commitStored(policy.pendingRevisionDecisions())
        XCTAssertEqual(policy.watermark, 53)
    }
}

// MARK: - record times

final class SibionicsGs3ReadingTimeTests: XCTestCase {

    private func timing(_ index: Int) -> SibionicsGs3Protocol.Record {
        SibionicsGs3Protocol.Record(index: index, glucoseX10: 60, trend: .notDetermined, ageRecords: 0, raw: [])
    }

    func testRepeatedClockCorrectionsKeepEveryStoredMinute() {
        let start: Int64 = 1_790_200_000_000
        var state = SibionicsGs3Anchor(anchorMilliseconds: start, minIndex: 0)
        for index in 51 ... 53 {
            let now = start + Int64(index + (index - 50) * 5) * minute
            state = SibionicsGs3ReadingTime.resolveAnchor(
                previousAnchorMilliseconds: state.anchorMilliseconds,
                previousMinIndex: state.minIndex,
                reference: timing(index),
                lastLiveIndex: index - 1,
                maxStoredIndex: 10,
                latestReadingMilliseconds: now - 6 * minute,
                now: now,
                priorAnchorMilliseconds: state.previousAnchorMilliseconds,
                boundaries: state.boundaries
            )
        }
        XCTAssertEqual(state, SibionicsGs3Anchor(
            anchorMilliseconds: 1_790_200_900_000,
            minIndex: 53,
            previousAnchorMilliseconds: 1_790_200_000_000,
            boundaries: [
                SibionicsGs3ClockBoundary(minIndex: 51, anchorMilliseconds: 1_790_200_300_000),
                SibionicsGs3ClockBoundary(minIndex: 52, anchorMilliseconds: 1_790_200_600_000)
            ]
        ))
        func time(_ index: Int, cursor: Int, revision: Bool = false) -> Int64? {
            SibionicsGs3ReadingTime.sampleMilliseconds(
                index: index, cursor: cursor, anchorMilliseconds: state.anchorMilliseconds,
                previousAnchorMilliseconds: state.previousAnchorMilliseconds, minIndex: state.minIndex,
                isRevision: revision, boundaries: state.boundaries
            )
        }
        let expected: [Int64] = [1_790_203_000_000, 1_790_203_360_000, 1_790_203_720_000, 1_790_204_080_000]
        for (offset, index) in (50 ... 53).enumerated() {
            XCTAssertEqual(time(index, cursor: 10), expected[offset])
            XCTAssertEqual(time(index, cursor: 53, revision: true), expected[offset])
        }
        XCTAssertNil(time(51, cursor: 52))
    }

    func testARolledBackPhoneClockKeepsTheStoredMinutes() {
        let anchor: Int64 = 1_790_200_000_000
        let latest = anchor + 20 * minute
        let forward = latest + 5 * minute
        let overlap = latest - 10 * minute

        func resolve(_ index: Int, now: Int64, previous: Int64 = 1_790_200_000_000, latestReading: Int64 = 1_790_201_200_000, stored: Int = 17) -> SibionicsGs3Anchor {
            SibionicsGs3ReadingTime.resolveAnchor(
                previousAnchorMilliseconds: previous,
                previousMinIndex: 0,
                reference: timing(index),
                lastLiveIndex: 20,
                maxStoredIndex: stored,
                latestReadingMilliseconds: latestReading,
                now: now
            )
        }
        func drift(_ now: Int64) -> Int64? {
            SibionicsGs3ReadingTime.backwardClockDrift(anchorMilliseconds: anchor, reference: timing(21), lastLiveIndex: 20, now: now)
        }

        // a replayed record never moves the anchor
        XCTAssertEqual(resolve(20, now: forward), SibionicsGs3Anchor(anchorMilliseconds: anchor, minIndex: 0))
        // back by 10 min while still inside stored minutes: keep the anchor
        XCTAssertEqual(resolve(21, now: overlap), SibionicsGs3Anchor(anchorMilliseconds: anchor, minIndex: 0))
        XCTAssertEqual(drift(overlap), -11 * minute)
        // once past the stored minutes, re-anchor and leave the colliding indices alone
        XCTAssertEqual(resolve(31, now: latest + minute), SibionicsGs3Anchor(anchorMilliseconds: 1_790_199_400_000, minIndex: 31, previousAnchorMilliseconds: anchor))
        // a forward correction moves the anchor at once and keeps the old one for the backfill
        XCTAssertEqual(resolve(21, now: forward), SibionicsGs3Anchor(anchorMilliseconds: 1_790_200_240_000, minIndex: 21, previousAnchorMilliseconds: anchor))
        XCTAssertNil(drift(forward))
        // the first anchor of a session
        XCTAssertEqual(resolve(21, now: forward, previous: 0, latestReading: 0, stored: 0), SibionicsGs3Anchor(anchorMilliseconds: 1_790_200_240_000, minIndex: 0))
    }

    func testBackfillKeepsTheAnchorItWasRecordedUnder() {
        let anchor: Int64 = 1_790_200_000_000
        let shifted: Int64 = 1_790_200_240_000
        func shiftedTime(_ index: Int) -> Int64? {
            SibionicsGs3ReadingTime.sampleMilliseconds(index: index, cursor: 17, anchorMilliseconds: shifted, previousAnchorMilliseconds: anchor, minIndex: 21)
        }
        XCTAssertNil(shiftedTime(17))
        XCTAssertEqual(shiftedTime(18), 1_790_201_080_000)
        XCTAssertEqual(shiftedTime(21), 1_790_201_500_000)

        let backward = anchor - 10 * minute
        func backfillTime(_ index: Int) -> Int64? {
            SibionicsGs3ReadingTime.sampleMilliseconds(index: index, cursor: 10, anchorMilliseconds: backward, previousAnchorMilliseconds: anchor, minIndex: 61)
        }
        XCTAssertEqual(backfillTime(49), 1_790_202_940_000)
        XCTAssertNil(backfillTime(51))
        XCTAssertEqual(backfillTime(61), 1_790_203_060_000)
    }
}

// MARK: - pages to readings

final class SibionicsGs3PageProcessorTests: XCTestCase {

    private typealias Frames = SibionicsGs3TestFrames

    private func page(_ command: UInt8, start: Int, trailer: Int = 0, _ records: [[UInt8]]) throws -> SibionicsGs3Protocol.GlucosePage {
        try Frames.page(Frames.pageFrame(command: command, start: start, trailer: trailer, records: records))
    }

    private func check(_ readings: [SibionicsGs3Reading], indices: [Int], times: [Int64], values: [Double], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(readings.map(\.index), indices, file: file, line: line)
        XCTAssertEqual(readings.map(\.sampleMilliseconds), times, file: file, line: line)
        XCTAssertEqual(readings.count, values.count, file: file, line: line)
        for (reading, value) in zip(readings, values) {
            isClose(reading.autoMgdl, value, file: file, line: line)
        }
    }

    /// The sensor's first history page: one warm-up record, one without a value yet, then corrections.
    private func firstPage(_ processor: SibionicsGs3PageProcessor) throws -> SibionicsGs3PageProcessor.Outcome {
        let page = try page(0x39, start: 1, [
            Frames.record(current: 100, deliveryState: 2),
            Frames.record(current: 101),
            Frames.record(current: 102, display: 99),
            Frames.record(current: 104),
            Frames.record(current: 103),
            Frames.record(current: 105, display: 100)
        ])
        return processor.process(page, isV3: true, nextCursor: 6, now: pageTime)
    }

    func testTheFirstHistoryPageIsTimedBackFromItsNewestRecord() throws {
        let processor = SibionicsGs3PageProcessor(progress: SibionicsGs3Progress())
        let outcome = try firstPage(processor)

        check(outcome.readings, indices: [3, 4, 5, 6],
              times: [1_799_999_820_000, 1_799_999_880_000, 1_799_999_940_000, 1_800_000_000_000],
              values: [178.2, 181.8, 180, 180])
        XCTAssertEqual(outcome.live?.index, 6)
        XCTAssertEqual(outcome.droppedCount, 1)
        XCTAssertFalse(outcome.held)

        let progress = processor.progress
        XCTAssertEqual(progress.cursor, 6)
        XCTAssertEqual(progress.anchorMilliseconds, 1_799_999_640_000)
        XCTAssertEqual(progress.lastLiveIndex, 6)
        XCTAssertEqual(progress.latestReadingMilliseconds, 1_800_000_000_000)
        isClose(progress.latestMgdl, 180)
        isClose(progress.latestRawMgdl, 189)
        XCTAssertEqual(progress.latestRawIndex, 6)
        XCTAssertEqual(progress.watermark, 6)
        XCTAssertEqual(progress.anchorIndex, 6)
        XCTAssertEqual(progress.anchorDelta, -5)
        XCTAssertTrue(progress.pendingRevisions.isEmpty)
    }

    func testTheNextLivePageGoesOnAfterARestartAndARolledBackClockHoldsAPage() throws {
        let first = SibionicsGs3PageProcessor(progress: SibionicsGs3Progress())
        _ = try firstPage(first)

        // a new processor from the saved progress, as after an app restart
        let processor = SibionicsGs3PageProcessor(progress: first.progress)
        let next = processor.process(try page(0x32, start: 7, [Frames.record(current: 108)]), isV3: true, nextCursor: 7, now: pageTime + minute)
        check(next.readings, indices: [7], times: [1_800_000_060_000], values: [185.4])
        XCTAssertEqual(next.live?.index, 7)
        XCTAssertEqual(processor.progress.watermark, 7)
        XCTAssertEqual(processor.progress.anchorDelta, -5)

        let saved = processor.progress
        let held = processor.process(try page(0x32, start: 8, [Frames.record(current: 110)]), isV3: true, nextCursor: 8, now: pageTime - 9 * minute)
        XCTAssertTrue(held.held)
        XCTAssertEqual(held.futureCount, 1)
        XCTAssertEqual(held.backwardDriftMilliseconds, -660_000)
        XCTAssertTrue(held.readings.isEmpty)
        XCTAssertEqual(processor.progress, saved)
    }

    func testALateValueOfTheSensorCorrectsTheMinutesBeforeIt() throws {
        let processor = SibionicsGs3PageProcessor(progress: SibionicsGs3Progress())
        let rawOnly = processor.process(
            try page(0x32, start: 51, [Frames.record(current: 120), Frames.record(current: 121)]),
            isV3: true, nextCursor: 0, now: pageTime
        )
        XCTAssertTrue(rawOnly.readings.isEmpty)
        XCTAssertNil(rawOnly.live)
        XCTAssertEqual(processor.progress.anchorMilliseconds, 1_799_996_880_000)

        let late = processor.process(
            try page(0x39, start: 50, trailer: 2, [Frames.record(current: 100, display: 90)]),
            isV3: true, nextCursor: 50, now: pageTime + minute / 2
        )
        check(late.readings, indices: [50, 51, 52],
              times: [1_799_999_880_000, 1_799_999_940_000, 1_800_000_000_000],
              values: [162, 198, 199.8])
        XCTAssertNil(late.live)
        XCTAssertEqual(processor.progress.cursor, 50)
        XCTAssertEqual(processor.progress.watermark, 50)
        XCTAssertEqual(processor.progress.anchorIndex, 50)
        XCTAssertEqual(processor.progress.anchorDelta, -10)
        XCTAssertTrue(processor.progress.pendingRevisions.isEmpty)
    }

    func testANearerValueRevisesTheCurrentReading() throws {
        var progress = SibionicsGs3Progress()
        progress.anchorMilliseconds = pageTime - 52 * minute
        progress.cursor = 49
        progress.latestReadingMilliseconds = pageTime - 3 * minute
        progress.lastLiveIndex = 49
        progress.watermark = 49
        progress.anchorIndex = 40
        progress.anchorDelta = -4
        let processor = SibionicsGs3PageProcessor(progress: progress)

        let live = processor.process(try page(0x32, start: 52, [Frames.record(current: 121)]), isV3: true, nextCursor: 49, now: pageTime)
        check(live.readings, indices: [52], times: [1_800_000_000_000], values: [210.6])
        XCTAssertEqual(live.live?.index, 52)

        let revision = processor.process(
            try page(0x39, start: 50, trailer: 1, [Frames.record(current: 100, display: 90), Frames.record(current: 105)]),
            isV3: true, nextCursor: 51, now: pageTime + minute / 2
        )
        check(revision.readings, indices: [50, 51, 52],
              times: [1_799_999_880_000, 1_799_999_940_000, 1_800_000_000_000],
              values: [162, 171, 199.8])
        XCTAssertNil(revision.live)
        isClose(processor.progress.latestMgdl, 199.8)
        XCTAssertEqual(processor.progress.cursor, 51)
        XCTAssertEqual(processor.progress.watermark, 52)
        XCTAssertEqual(processor.progress.anchorIndex, 50)
        XCTAssertEqual(processor.progress.anchorDelta, -10)
    }

    func testV2SensorsGiveTheirOwnValues() throws {
        let processor = SibionicsGs3PageProcessor(progress: SibionicsGs3Progress())
        let outcome = processor.process(
            try page(0x39, start: 1, [Frames.record(current: 55), Frames.record(current: 0), Frames.record(current: 610)]),
            isV3: false, nextCursor: 3, now: pageTime
        )
        check(outcome.readings, indices: [1], times: [1_799_999_880_000], values: [99])
        XCTAssertNil(outcome.readings.first?.rawMgdl)
        XCTAssertEqual(outcome.droppedCount, 2)
        XCTAssertEqual(processor.progress.cursor, 3)
    }
}

// MARK: - stored state and timing rules

final class SibionicsGs3StateTests: XCTestCase {

    func testTheDeviceStoreKeepsAndForgetsTheState() {
        let address = "gs3-test-\(UUID().uuidString)"
        defer { SibionicsGs3DeviceStore.clear(address: address) }
        XCTAssertEqual(SibionicsGs3DeviceStore.load(address: address), SibionicsGs3DeviceState())

        SibionicsGs3DeviceStore.update(address: address) { state in
            state.identity = [1, 2, 3, 4, 5, 6]
            state.usesV2 = true
            state.progress.cursor = 12
            state.progress.boundaries = [SibionicsGs3ClockBoundary(minIndex: 3, anchorMilliseconds: 5)]
            state.progress.latestReadingMilliseconds = 1_800_000_000_000
            state.problem = .authRejected
            state.lastTrend = .rising
        }
        let restored = SibionicsGs3DeviceStore.load(address: address)
        XCTAssertEqual(restored.identity, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(restored.usesV2, true)
        XCTAssertEqual(restored.progress.cursor, 12)
        XCTAssertEqual(restored.progress.boundaries, [SibionicsGs3ClockBoundary(minIndex: 3, anchorMilliseconds: 5)])
        XCTAssertEqual(restored.lastReadingDate, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(restored.problem, .authRejected)
        XCTAssertEqual(restored.lastTrend, .rising)

        SibionicsGs3DeviceStore.clear(address: address)
        XCTAssertEqual(SibionicsGs3DeviceStore.load(address: address), SibionicsGs3DeviceState())
    }

    func testTheReconnectWaitGrowsAndStaysShortOnceTheSensorHasDelivered() {
        XCTAssertEqual((1 ... 6).map { SibionicsGs3Policy.reconnectDelay(failures: $0, hasDelivered: false) }, [5, 10, 20, 40, 60, 60])
        XCTAssertEqual((1 ... 3).map { SibionicsGs3Policy.reconnectDelay(failures: $0, hasDelivered: true) }, [5, 8, 8])
        XCTAssertEqual(SibionicsGs3Policy.reconnectDelay(failures: 0, hasDelivered: false), 5)
    }

    func testAnyNamedSensorButASibionics2IsOffered() {
        XCTAssertTrue(SibionicsGs3Policy.isCandidate(name: "GS3-001"))
        XCTAssertFalse(SibionicsGs3Policy.isCandidate(name: "P123ABCD45"))
        XCTAssertFalse(SibionicsGs3Policy.isCandidate(name: "  "))
        XCTAssertFalse(SibionicsGs3Policy.isCandidate(name: nil))
    }
}
