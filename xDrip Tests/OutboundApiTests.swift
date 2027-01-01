//
//  OutboundApiTests.swift
//  xdripTests
//
//  Outbound API (Telegram bot, JSON webhook and InfluxDB): template, trigger, interval, message editing,
//  validation, requests, responses and the dispatcher. Expected values of the pure helpers come
//  from a Python port of the same logic (scratchpad outbound_port.py; the InfluxDB ones from
//  tools/influx_line_protocol_reference.py), not from reading the code.
//

import XCTest
@testable import xdrip

/// Answers with the queued responses (200 and an empty body when none is left) and keeps the requests.
private final class FakeOutboundTransport: OutboundApiTransport {
    var responses: [(Int, String)] = []
    var failure: Error?
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        requests.append(request)
        if let failure = failure { throw failure }
        let next = responses.isEmpty ? (200, "") : responses.removeFirst()
        return (statusCode: next.0, body: Data(next.1.utf8))
    }

    func json(at index: Int) -> [String: Any] {
        guard requests.indices.contains(index), let body = requests[index].httpBody,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return [:] }
        return object
    }
}

@MainActor final class OutboundApiTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let token = "123456:ABC-def_1"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "OutboundApiTests")!
        defaults.removePersistentDomain(forName: "OutboundApiTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "OutboundApiTests")
    }

    // MARK: Helpers

    private func reading(mgdl: Double = 123.4, slope: Double? = -1.2345, trend: String = "FortyFiveDown", isMmol: Bool = false,
                         test: Bool = false, at seconds: Double = 1_800_000_000, sensor: String = "S1", eventId: String? = nil) -> OutboundApiReading {
        let timestamp = Date(timeIntervalSince1970: seconds)
        var reading = OutboundApiReading(eventId: "", sensorId: sensor, timestamp: timestamp, mgdl: mgdl, slopeMgdlPerMinute: slope,
                                         trendName: trend, isMmol: isMmol, test: test)
        reading.eventId = eventId ?? OutboundApiReading.makeEventId(sensorId: sensor, timeMillis: reading.timeMillis, mgdl: reading.roundedMgdl)
        return reading
    }

    private func telegramDestination(template: String = "{value} {unit} {trend_arrow}") -> OutboundApiDestination {
        OutboundApiDestination(name: "Family", preset: .telegramBot, chatId: "42", messageTemplate: template)
    }

    private func makeStore() -> (store: OutboundApiStore, secrets: OutboundApiMemorySecretStore) {
        let secrets = OutboundApiMemorySecretStore()
        return (OutboundApiStore(defaults: defaults, secretStore: secrets), secrets)
    }

    private func makeDispatcher(_ transport: FakeOutboundTransport) -> (dispatcher: OutboundApiDispatcher, store: OutboundApiStore) {
        let store = makeStore().store
        return (OutboundApiDispatcher(store: store, transport: transport), store)
    }

    private func deliver(_ dispatcher: OutboundApiDispatcher, _ destination: OutboundApiDestination, _ secrets: OutboundApiSecrets,
                         _ reading: OutboundApiReading, now: Date, previousSeenAt: Date? = nil) async -> OutboundApiDeliveryResult {
        await dispatcher.deliver(destination: destination, secrets: secrets, reading: reading, previousSeenAt: previousSeenAt,
                                 now: now, formatTime: { _ in "T" })
    }

    private let sent77 = #"{"ok":true,"result":{"message_id":77}}"#

    // MARK: Template

    func testRenderReplacesKnownPlaceholdersOnly() {
        let values = ["value": "120", "unit": "mg/dL", "trend_arrow": "\u{2192}", "mgdl": "120"]
        XCTAssertEqual(OutboundApiTemplate.render("{value} {unit} {trend_arrow} {foo} {{mgdl}} {} {va lue}", values: values),
                       "120 mg/dL \u{2192} {foo} {120} {} {va lue}")
    }

    func testRenderDoesNotScanInsertedValuesAgain() {
        XCTAssertEqual(OutboundApiTemplate.render("{a}{b}", values: ["a": "{b}", "b": "X"]), "{b}X")
    }

    func testRenderEscapesValuesForJSON() {
        let message = "He said \"hi\"\n\\ tab\t ctl\u{01} \u{E9}"
        let body = OutboundApiTemplate.render(#"{"text": "{message}", "n": {mgdl}}"#, values: ["message": message, "mgdl": "120"], escapeJSON: true)
        XCTAssertEqual(body, #"{"text": "He said \"hi\"\n\\ tab\t ctl\u0001 é", "n": 120}"#)
        let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        XCTAssertEqual(object?["text"] as? String, message)
        XCTAssertEqual(object?["n"] as? Int, 120)
    }

    func testNumberHasDotAndNoMinusOnZero() {
        XCTAssertEqual(OutboundApiTemplate.number(-0.04, decimals: 1), "0.0")
        XCTAssertEqual(OutboundApiTemplate.number(-0.06, decimals: 1), "-0.1")
        XCTAssertEqual(OutboundApiTemplate.number(2.5, decimals: 3), "2.500")
        XCTAssertEqual(OutboundApiTemplate.number(180 * ConstantsBloodGlucose.mgDlToMmoll, decimals: 2), "9.99")
        XCTAssertEqual(OutboundApiTemplate.number(180 * ConstantsBloodGlucose.mgDlToMmoll, decimals: 1), "10.0")
        XCTAssertEqual(OutboundApiTemplate.number(Double.nan, decimals: 1), "")
    }

    func testValuesOfAReadingInMmol() {
        let values = OutboundApiTemplate.values(reading: reading(mgdl: 123.4, slope: -1.2345, trend: "FortyFiveDown", isMmol: true),
                                                recipient: "42", lowMgdl: 70, highMgdl: 180,
                                                formatTime: { "T" + String(Int($0.timeIntervalSince1970)) })
        XCTAssertEqual(values["value"], "6.8")
        XCTAssertEqual(values["unit"], "mmol/L")
        XCTAssertEqual(values["mgdl"], "123")
        XCTAssertEqual(values["mmol"], "6.85")
        XCTAssertEqual(values["trend"], "FortyFiveDown")
        XCTAssertEqual(values["trend_arrow"], "\u{2198}")
        XCTAssertEqual(values["rate_mgdl"], "-1.2")
        XCTAssertEqual(values["rate_mmol"], "-0.069")
        XCTAssertEqual(values["status"], "in_range")
        XCTAssertEqual(values["status_emoji"], "\u{1F7E2}")
        XCTAssertEqual(values["time"], "T1800000000")
        XCTAssertEqual(values["timestamp"], "1800000000000")
        XCTAssertEqual(values["sensor"], "S1")
        XCTAssertEqual(values["event_id"], "S1:1800000000000:123")
        XCTAssertEqual(values["recipient"], "42")
        XCTAssertEqual(values["test"], "false")
    }

    func testValuesOfAHighReadingWithoutSlopeOrTrend() {
        let values = OutboundApiTemplate.values(reading: reading(mgdl: 250, slope: nil, trend: "", test: true, at: 1_800_000_060.5, sensor: "", eventId: "e"),
                                                recipient: "", lowMgdl: 70, highMgdl: 180, formatTime: { _ in "T" })
        XCTAssertEqual(values["value"], "250")
        XCTAssertEqual(values["unit"], "mg/dL")
        XCTAssertEqual(values["mmol"], "13.88")
        XCTAssertEqual(values["rate_mgdl"], "")
        XCTAssertEqual(values["rate_mmol"], "")
        XCTAssertEqual(values["trend"], "")
        XCTAssertEqual(values["trend_arrow"], "")
        XCTAssertEqual(values["status"], "high")
        XCTAssertEqual(values["status_emoji"], "\u{1F7E1}")
        XCTAssertEqual(values["timestamp"], "1800000060500")
        XCTAssertEqual(values["test"], "true")
    }

    func testValuesOfALowReading() {
        let values = OutboundApiTemplate.values(reading: reading(mgdl: 65, slope: 0, trend: "Flat"), recipient: "", lowMgdl: 70, highMgdl: 180,
                                                formatTime: { _ in "T" })
        XCTAssertEqual(values["status"], "low")
        XCTAssertEqual(values["status_emoji"], "\u{1F534}")
        XCTAssertEqual(values["mmol"], "3.61")
        XCTAssertEqual(values["rate_mgdl"], "0.0")
        XCTAssertEqual(values["trend_arrow"], "\u{2192}")
    }

    func testTrendArrows() {
        XCTAssertEqual(OutboundApiTrend.arrow(forName: "DoubleUp"), "\u{2191}\u{2191}")
        XCTAssertEqual(OutboundApiTrend.arrow(forName: "DoubleDown"), "\u{2193}\u{2193}")
        XCTAssertEqual(OutboundApiTrend.arrow(forName: "NOT COMPUTABLE"), "")
        XCTAssertEqual(OutboundApiTrend.knownName("SingleUp"), "SingleUp")
        XCTAssertEqual(OutboundApiTrend.knownName("NONE"), "")
    }

    func testReadingRoundsToTheNearestMgdl() {
        XCTAssertEqual(reading(mgdl: 123.4).roundedMgdl, 123)
        XCTAssertEqual(reading(mgdl: 123.5).roundedMgdl, 124)
        XCTAssertEqual(reading(mgdl: Double.nan).roundedMgdl, 0)
        XCTAssertEqual(OutboundApiReading.makeEventId(sensorId: "S1", timeMillis: 5, mgdl: 100), "S1:5:100")
    }

    // MARK: Trigger and interval

    func testTriggerModes() {
        let levels = [0, 69, 70, 71, 100, 179, 180, 181]
        func table(_ mode: OutboundApiTriggerMode) -> [Bool] {
            levels.map { OutboundApiTrigger.shouldSend(mode: mode, lowMgdl: 70, highMgdl: 180, mgdl: $0) }
        }
        XCTAssertEqual(table(.always), [false, true, true, true, true, true, true, true])
        XCTAssertEqual(table(.atOrBelow), [false, true, true, false, false, false, false, false])
        XCTAssertEqual(table(.atOrAbove), [false, false, false, false, false, false, true, true])
        XCTAssertEqual(table(.outsideRange), [false, true, true, false, false, false, true, true])
    }

    func testTriggerThresholdsAreClamped() {
        XCTAssertTrue(OutboundApiTrigger.shouldSend(mode: .atOrBelow, lowMgdl: 0, highMgdl: 180, mgdl: 1))
        XCTAssertFalse(OutboundApiTrigger.shouldSend(mode: .atOrBelow, lowMgdl: 0, highMgdl: 180, mgdl: 2))
        XCTAssertTrue(OutboundApiTrigger.shouldSend(mode: .atOrAbove, lowMgdl: 70, highMgdl: 900, mgdl: 600))
        XCTAssertFalse(OutboundApiTrigger.shouldSend(mode: .atOrAbove, lowMgdl: 70, highMgdl: 900, mgdl: 599))
    }

    func testStatusBelowLowAndAboveHigh() {
        let statuses = [0, 69, 70, 180, 181].map { OutboundApiTrigger.status(lowMgdl: 70, highMgdl: 180, mgdl: $0) }
        XCTAssertEqual(statuses, [.inRange, .low, .inRange, .inRange, .high])
    }

    func testIntervalGateKeepsTenSecondsOfSlack() {
        func check(_ seconds: Double) -> OutboundApiGateResult {
            OutboundApiIntervalGate.check(eventId: "b", lastEventId: "a", readingDate: t0.addingTimeInterval(seconds),
                                          lastQueuedReadingDate: t0, minIntervalMinutes: 5)
        }
        XCTAssertEqual([0.0, 288.0, 289.0].map(check), [.tooSoon, .tooSoon, .tooSoon])
        XCTAssertEqual([290.0, 300.0, 301.0].map(check), [.allowed, .allowed, .allowed])
    }

    func testIntervalGateDuplicatesAndNoInterval() {
        XCTAssertEqual(OutboundApiIntervalGate.check(eventId: "a", lastEventId: "a", readingDate: t0.addingTimeInterval(999),
                                                     lastQueuedReadingDate: t0, minIntervalMinutes: 5), .duplicate)
        XCTAssertEqual(OutboundApiIntervalGate.check(eventId: "b", lastEventId: "a", readingDate: t0, lastQueuedReadingDate: t0,
                                                     minIntervalMinutes: 0), .allowed)
        XCTAssertEqual(OutboundApiIntervalGate.check(eventId: "b", lastEventId: "a", readingDate: t0.addingTimeInterval(-100),
                                                     lastQueuedReadingDate: t0, minIntervalMinutes: 0), .allowed)
        XCTAssertEqual(OutboundApiIntervalGate.check(eventId: "b", lastEventId: "a", readingDate: t0.addingTimeInterval(1),
                                                     lastQueuedReadingDate: nil, minIntervalMinutes: 5), .allowed)
    }

    func testPowerSavingRaisesTheIntervalToFiveMinutes() {
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: 0, powerSavingThrottle: true), 5)
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: 10, powerSavingThrottle: true), 10)
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: 3, powerSavingThrottle: false), 3)
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: -2, powerSavingThrottle: false), 0)
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: 5, powerSavingThrottle: true), 5)
        XCTAssertEqual(OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: 3, powerSavingThrottle: true), 5)
    }

    // MARK: Decision

    private func decide(mode: OutboundApiTriggerMode = .always, interval: Int = 5, mgdl: Double = 120, lastEvent: String = "",
                        lastQueued: Date? = nil, now: Double = 5, throttle: Bool = false) -> OutboundApiDecision {
        var destination = OutboundApiDestination(name: "x", preset: .telegramBot, minIntervalMinutes: interval, triggerMode: mode)
        destination.triggerLowMgdl = 70
        destination.triggerHighMgdl = 180
        var state = OutboundApiDestinationState()
        state.lastQueuedEventId = lastEvent
        state.lastQueuedReadingAt = lastQueued
        return OutboundApiPlanner.decide(destination: destination, state: state, reading: reading(mgdl: mgdl, eventId: "e1"),
                                         now: t0.addingTimeInterval(now), powerSavingThrottle: throttle)
    }

    func testDecisionSendsAFirstRecentReading() {
        XCTAssertEqual(decide(), .send)
    }

    func testDecisionSkipsAnUnusableReadingAndAnOldOne() {
        XCTAssertEqual(decide(mgdl: 0), .skip(.invalidReading))
        XCTAssertEqual(decide(now: 15 * 60), .send)
        XCTAssertEqual(decide(now: 15 * 60 + 1), .skip(.oldReading))
    }

    func testDecisionAppliesTheTriggerBeforeTheInterval() {
        XCTAssertEqual(decide(mode: .outsideRange, mgdl: 120), .skip(.trigger))
        XCTAssertEqual(decide(mode: .outsideRange, mgdl: 60), .send)
    }

    func testDecisionSkipsADuplicateAndAReadingThatIsTooSoon() {
        XCTAssertEqual(decide(lastEvent: "e1", lastQueued: t0.addingTimeInterval(-600)), .skip(.duplicate))
        XCTAssertEqual(decide(lastEvent: "e0", lastQueued: t0.addingTimeInterval(-120)), .skip(.interval))
        XCTAssertEqual(decide(interval: 0, lastEvent: "e0", lastQueued: t0.addingTimeInterval(-60)), .send)
    }

    func testDecisionUnderPowerSavingSendsOneReadingPerFiveMinutes() {
        XCTAssertEqual(decide(interval: 0, lastEvent: "e0", lastQueued: t0.addingTimeInterval(-60), throttle: true), .skip(.interval))
        XCTAssertEqual(decide(interval: 0, lastEvent: "e0", lastQueued: t0.addingTimeInterval(-300), throttle: true), .send)
    }

    // MARK: Editing the last Telegram message

    private func bubble() -> OutboundApiBubble { OutboundApiBubble(messageId: 77, sentAt: t0, mgdl: 120) }

    private func plan(refresh: Bool = true, window: Int = 15, suppress: Int = 1, bubble: OutboundApiBubble?, mgdl: Int, isTest: Bool = false,
                      after seconds: Double) -> OutboundApiBubbleAction {
        OutboundApiBubblePlanner.plan(refreshEnabled: refresh, windowMinutes: window, suppressBelowMgdl: suppress, bubble: bubble,
                                      mgdl: mgdl, isTest: isTest, now: t0.addingTimeInterval(seconds))
    }

    func testPlanSendsWhenThereIsNothingToEdit() {
        XCTAssertEqual(plan(bubble: nil, mgdl: 120, after: 0), .send)
        XCTAssertEqual(plan(bubble: OutboundApiBubble(messageId: 0, sentAt: t0, mgdl: 120), mgdl: 125, after: 60), .send)
        XCTAssertEqual(plan(refresh: false, bubble: bubble(), mgdl: 125, after: 60), .send)
    }

    func testPlanEditsOrSkipsInsideTheWindow() {
        XCTAssertEqual(plan(bubble: bubble(), mgdl: 125, after: 180), .edit(messageId: 77))
        XCTAssertEqual(plan(bubble: bubble(), mgdl: 120, after: 180), .suppress(messageId: 77))
        XCTAssertEqual(plan(bubble: bubble(), mgdl: 120, isTest: true, after: 180), .edit(messageId: 77))
        XCTAssertEqual(plan(suppress: 0, bubble: bubble(), mgdl: 120, after: 60), .edit(messageId: 77))
        XCTAssertEqual(plan(suppress: 5, bubble: bubble(), mgdl: 123, after: 60), .suppress(messageId: 77))
        XCTAssertEqual(plan(suppress: 5, bubble: bubble(), mgdl: 125, after: 60), .edit(messageId: 77))
    }

    func testPlanStartsANewMessageAfterTheWindow() {
        XCTAssertEqual(plan(bubble: bubble(), mgdl: 120, after: 900), .suppress(messageId: 77))
        XCTAssertEqual(plan(bubble: bubble(), mgdl: 120, after: 901), .send)
        XCTAssertEqual(plan(window: 0, bubble: bubble(), mgdl: 125, after: 60), .edit(messageId: 77))
        XCTAssertEqual(plan(window: 0, bubble: bubble(), mgdl: 125, after: 61), .send)
    }

    // MARK: Gap notice

    private func gap(enabled: Bool = true, stale: Int = 10, missed: Int = 15, hasBubble: Bool = true, previous: Date? = nil,
                     after seconds: Double) -> OutboundApiGapKind? {
        OutboundApiBubblePlanner.gapNotice(enabled: enabled, staleMinutes: stale, missedMinutes: missed, hasBubble: hasBubble,
                                           previousSeenAt: previous ?? t0, now: t0.addingTimeInterval(seconds))
    }

    func testGapNoticeStaleThenMissed() {
        XCTAssertNil(gap(after: 599))
        XCTAssertEqual(gap(after: 600), .stale)
        XCTAssertEqual(gap(after: 899), .stale)
        XCTAssertEqual(gap(after: 900), .missed)
        XCTAssertEqual(gap(after: 1200), .missed)
    }

    func testGapNoticeNeedsAnEnabledNoticeAnEarlierMessageAndAPreviousReading() {
        XCTAssertNil(gap(enabled: false, after: 2000))
        XCTAssertNil(gap(hasBubble: false, after: 2000))
        XCTAssertNil(OutboundApiBubblePlanner.gapNotice(enabled: true, staleMinutes: 10, missedMinutes: 15, hasBubble: true,
                                                        previousSeenAt: nil, now: t0.addingTimeInterval(2000)))
    }

    func testGapNoticeKeepsMissedAfterStale() {
        XCTAssertEqual(gap(stale: 10, missed: 5, after: 659), .stale)
        XCTAssertEqual(gap(stale: 10, missed: 5, after: 660), .missed)
        XCTAssertEqual(gap(stale: 10, missed: 5, after: 600), .stale)
        XCTAssertEqual(gap(stale: 0, missed: 0, after: 60), .stale)
        XCTAssertEqual(gap(stale: 0, missed: 0, after: 120), .missed)
    }

    // MARK: Validation

    func testTelegramToken() {
        XCTAssertEqual(OutboundApiValidation.normalizedTelegramToken("  bot123456:ABC-def_1 \n"), "123456:ABC-def_1")
        XCTAssertTrue(OutboundApiValidation.isTelegramToken("123456:ABC-def_1"))
        for bad in ["123456", ":abc", "12a:abc", "123:ab/c", "123:", "123:ab c"] {
            XCTAssertFalse(OutboundApiValidation.isTelegramToken(bad), bad)
        }
    }

    func testTelegramRecipient() {
        for good in ["123456", "-1001234567890", "@mychannel"] {
            XCTAssertTrue(OutboundApiValidation.isTelegramRecipient(good), good)
        }
        for bad in ["@", "abc", "-", "12 3", "@my channel", "--1"] {
            XCTAssertFalse(OutboundApiValidation.isTelegramRecipient(bad), bad)
        }
    }

    func testRecipientsAreSplitOnCommaSemicolonAndNewline() {
        var destination = telegramDestination()
        destination.chatId = "42, -100123;@chan\n  \n7"
        XCTAssertEqual(destination.recipients, ["42", "-100123", "@chan", "7"])
    }

    func testConfigurationIssues() {
        var telegram = telegramDestination()
        XCTAssertNil(OutboundApiValidation.issue(for: telegram, secrets: OutboundApiSecrets(token: token)))
        XCTAssertEqual(OutboundApiValidation.issue(for: telegram, secrets: OutboundApiSecrets()), .missingToken)
        XCTAssertEqual(OutboundApiValidation.issue(for: telegram, secrets: OutboundApiSecrets(token: "abc")), .invalidToken)
        telegram.chatId = ""
        XCTAssertEqual(OutboundApiValidation.issue(for: telegram, secrets: OutboundApiSecrets(token: token)), .missingChatId)
        telegram.chatId = "42, nope"
        XCTAssertEqual(OutboundApiValidation.issue(for: telegram, secrets: OutboundApiSecrets(token: token)), .invalidChatId)

        let webhook = OutboundApiDestination(name: "Hook", preset: .customJSON)
        XCTAssertEqual(OutboundApiValidation.issue(for: webhook, secrets: OutboundApiSecrets()), .missingURL)
        XCTAssertEqual(OutboundApiValidation.issue(for: webhook, secrets: OutboundApiSecrets(url: "example.com/hook")), .invalidURL)
        XCTAssertEqual(OutboundApiValidation.issue(for: webhook, secrets: OutboundApiSecrets(url: "ftp://example.com/hook")), .invalidURL)
        XCTAssertNil(OutboundApiValidation.issue(for: webhook, secrets: OutboundApiSecrets(url: "https://example.com/hook")))
    }

    func testThresholdsAreEditedInTheUsersUnit() {
        XCTAssertEqual(OutboundApiValidation.displayThreshold(mgdl: 70, isMmol: true), 3.9, accuracy: 1e-9)
        XCTAssertEqual(OutboundApiValidation.displayThreshold(mgdl: 180, isMmol: true), 10.0, accuracy: 1e-9)
        XCTAssertEqual(OutboundApiValidation.displayThreshold(mgdl: 70, isMmol: false), 70.0, accuracy: 1e-9)
        XCTAssertEqual(OutboundApiValidation.thresholdMgdl(display: 3.9, isMmol: true), 70)
        XCTAssertEqual(OutboundApiValidation.thresholdMgdl(display: 10.0, isMmol: true), 180)
        XCTAssertEqual(OutboundApiValidation.thresholdMgdl(display: 4.5, isMmol: true), 81)
        XCTAssertEqual(OutboundApiValidation.thresholdMgdl(display: 70.0, isMmol: false), 70)
    }

    // MARK: Requests

    func testHeadersAreParsedLineByLine() {
        let raw = "Authorization: Bearer abc\n  X-Key :  v: 1 \nContent-Type: text/plain\nbad line\n: novalue\nEmpty:\n\nBad Name: x\r\nX-Two: 2"
        XCTAssertEqual(OutboundApiRequestBuilder.parseHeaders(raw).map { $0.name + "=" + $0.value },
                       ["Authorization=Bearer abc", "X-Key=v: 1", "X-Two=2"])
    }

    func testTelegramRequest() {
        let request = OutboundApiRequestBuilder.telegramRequest(method: "sendMessage", token: "bot" + token + " ",
                                                                payload: ["chat_id": "42", "text": "hi"])
        XCTAssertEqual(request?.url?.absoluteString, "https://api.telegram.org/bot123456:ABC-def_1/sendMessage")
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=UTF-8")
        let body = request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(body?["chat_id"] as? String, "42")
        XCTAssertEqual(body?["text"] as? String, "hi")
    }

    func testTelegramRequestNeedsARealTokenAndLimitsTheText() {
        XCTAssertNil(OutboundApiRequestBuilder.telegramRequest(method: "sendMessage", token: "abc", payload: ["text": "x"]))
        let long = String(repeating: "a", count: 5000)
        let request = OutboundApiRequestBuilder.telegramRequest(method: "sendMessage", token: token, payload: ["chat_id": "1", "text": long])
        let body = request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual((body?["text"] as? String)?.count, 4096)
    }

    func testWebhookRequestAppliesHeadersButNotContentType() {
        let request = OutboundApiRequestBuilder.webhookRequest(url: URL(string: "https://example.com/hook")!,
                                                               headers: "Authorization: Bearer abc\nContent-Type: text/plain", body: Data("{}".utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=UTF-8")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.httpBody, Data("{}".utf8))
    }

    func testStandardBody() throws {
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        let data = OutboundApiRequestBuilder.standardBody(destination: destination, reading: reading(), message: "m", status: .inRange)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["schema"] as? String, "xdrip.outbound.glucose.v1")
        XCTAssertEqual(object["type"] as? String, "glucose")
        XCTAssertEqual(object["destination_id"] as? String, destination.id)
        XCTAssertEqual(object["destination_preset"] as? String, "custom_json")
        XCTAssertEqual(object["event_id"] as? String, "S1:1800000000000:123")
        XCTAssertEqual(object["test"] as? Bool, false)
        XCTAssertEqual(object["app"] as? String, ConstantsHomeView.applicationName)
        XCTAssertEqual(object["sensor_id"] as? String, "S1")
        XCTAssertEqual((object["timestamp"] as? NSNumber)?.int64Value, 1_800_000_000_000)
        XCTAssertEqual(object["glucose_mgdl"] as? Int, 123)
        XCTAssertEqual(try XCTUnwrap(object["glucose_mmol"] as? Double), 6.85, accuracy: 1e-9)
        XCTAssertEqual(object["display_value"] as? String, "123")
        XCTAssertEqual(object["display_unit"] as? String, "mg/dL")
        XCTAssertEqual(object["trend"] as? String, "FortyFiveDown")
        XCTAssertEqual(object["trend_arrow"] as? String, "\u{2198}")
        XCTAssertEqual(object["status"] as? String, "in_range")
        XCTAssertEqual(object["message"] as? String, "m")
        XCTAssertEqual(try XCTUnwrap(object["rate_mgdl_per_min"] as? Double), -1.2345, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(object["rate_mmol_per_min"] as? Double), -0.06851475, accuracy: 1e-9)
    }

    func testStandardBodyWithoutASlopeHasNoRate() throws {
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        let data = OutboundApiRequestBuilder.standardBody(destination: destination, reading: reading(slope: nil), message: "m", status: .inRange)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["rate_mgdl_per_min"])
        XCTAssertNil(object["rate_mmol_per_min"])
    }

    // MARK: Responses and redaction

    func testTelegramResponses() {
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 200, body: Data(sent77.utf8)),
                       OutboundApiResponse(code: 200, ok: true, retryable: false, error: nil, messageId: 77))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 200, body: Data(#"{"ok":true}"#.utf8)),
                       OutboundApiResponse(code: 200, ok: true, retryable: false, error: nil, messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 400, body: Data(#"{"ok":false,"error_code":400,"description":"Bad Request: message is not modified"}"#.utf8)),
                       OutboundApiResponse(code: 400, ok: false, retryable: false, error: "Bad Request: message is not modified", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 429, body: Data(#"{"ok":false,"error_code":429,"description":"Too Many Requests: retry after 5"}"#.utf8)),
                       OutboundApiResponse(code: 429, ok: false, retryable: true, error: "Too Many Requests: retry after 5", messageId: nil))
    }

    func testTelegramErrorBodyWinsOverAnOkStatus() {
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 200, body: Data(#"{"ok":false,"description":"odd"}"#.utf8)),
                       OutboundApiResponse(code: 200, ok: false, retryable: false, error: "odd", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 404, body: Data(#"{"ok":false,"error_code":404}"#.utf8)),
                       OutboundApiResponse(code: 404, ok: false, retryable: false, error: "Telegram API error", messageId: nil))
    }

    func testTelegramResponsesThatAreNotJSON() {
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 502, body: Data()),
                       OutboundApiResponse(code: 502, ok: false, retryable: true, error: "HTTP 502", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 401, body: Data("not json".utf8)),
                       OutboundApiResponse(code: 401, ok: false, retryable: false, error: "not json", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.telegram(statusCode: 200, body: Data("not json".utf8)),
                       OutboundApiResponse(code: 200, ok: true, retryable: false, error: nil, messageId: nil))
    }

    func testWebhookResponses() {
        XCTAssertEqual(OutboundApiResponseParser.webhook(statusCode: 204, body: Data()),
                       OutboundApiResponse(code: 204, ok: true, retryable: false, error: nil, messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.webhook(statusCode: 500, body: Data("boom".utf8)),
                       OutboundApiResponse(code: 500, ok: false, retryable: true, error: "boom", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.webhook(statusCode: 404, body: Data()),
                       OutboundApiResponse(code: 404, ok: false, retryable: false, error: "HTTP 404", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.webhook(statusCode: 429, body: Data(" slow down ".utf8)),
                       OutboundApiResponse(code: 429, ok: false, retryable: true, error: "slow down", messageId: nil))
    }

    func testRedactionHidesSecretsLongestFirst() {
        XCTAssertEqual(OutboundApiRedactor.redact("Failed 123456:ABC-def_1 at https://example.com/hook?key=SECRET99 ok",
                                                  secrets: ["123456:ABC-def_1", "https://example.com/hook?key=SECRET99", "", "abc"]),
                       "Failed *** at *** ok")
        XCTAssertEqual(OutboundApiRedactor.redact("token 123456:ABC and 123456:ABCDEF", secrets: ["123456:ABC", "123456:ABCDEF"]),
                       "token *** and ***")
    }

    func testRedactionAlsoHidesConfiguredHeaderValues() {
        let secrets = OutboundApiSecrets(token: "", url: "https://example.com/hook",
                                         headers: "Authorization: Bearer s3cr3t-token\nX-Api-Key: key-12345\nbad line")
        let hidden = OutboundApiRedactor.hiddenValues(for: secrets)
        XCTAssertEqual(OutboundApiRedactor.redact("denied: Bearer s3cr3t-token / key-12345 / s3cr3t-token", secrets: hidden),
                       "denied: *** / *** / ***")
    }

    // MARK: Store

    func testSecretsStayOutOfUserDefaults() {
        let (store, secretStore) = makeStore()
        var destination = telegramDestination()
        destination.bodyTemplate = ""
        store.upsert(destination, secrets: OutboundApiSecrets(token: token, url: "https://example.com/hook?key=SECRET99",
                                                              headers: "Authorization: Bearer abc123"))
        let stored = defaults.data(forKey: OutboundApiStore.destinationsKey).map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertFalse(stored.isEmpty)
        for secret in ["ABC-def_1", "SECRET99", "abc123"] {
            XCTAssertFalse(stored.contains(secret), secret)
        }
        let again = OutboundApiStore(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(again.destinations, [destination])
        XCTAssertEqual(again.secrets(id: destination.id).token, token)
        XCTAssertEqual(again.secrets(id: destination.id).headers, "Authorization: Bearer abc123")
    }

    func testOnlyEnabledCompleteDestinationsAreReady() {
        let (store, _) = makeStore()
        let ready = telegramDestination()
        var off = telegramDestination()
        off.enabled = false
        let incomplete = telegramDestination()
        store.upsert(ready, secrets: OutboundApiSecrets(token: token))
        store.upsert(off, secrets: OutboundApiSecrets(token: token))
        store.upsert(incomplete, secrets: OutboundApiSecrets(token: "abc"))
        XCTAssertEqual(store.readyDestinations().map { $0.destination.id }, [ready.id])
    }

    func testRemovingADestinationRemovesItsSecretsAndState() {
        let (store, secretStore) = makeStore()
        let destination = telegramDestination()
        store.upsert(destination, secrets: OutboundApiSecrets(token: token))
        store.updateState(id: destination.id) { $0.lastError = "x" }
        store.remove(id: destination.id)
        XCTAssertTrue(store.destinations.isEmpty)
        XCTAssertTrue(secretStore.load(id: destination.id).isEmpty)
        XCTAssertNil(store.state(id: destination.id).lastError)
    }

    func testStateSurvivesANewStore() {
        let (store, secretStore) = makeStore()
        store.updateState(id: "a") {
            $0.lastSeenAt = t0
            $0.bubbles["42"] = OutboundApiBubble(messageId: 9, sentAt: t0, mgdl: 101)
        }
        let again = OutboundApiStore(defaults: defaults, secretStore: secretStore)
        XCTAssertEqual(again.state(id: "a").lastSeenAt, t0)
        XCTAssertEqual(again.state(id: "a").bubbles["42"], OutboundApiBubble(messageId: 9, sentAt: t0, mgdl: 101))
    }

    func testADestinationSavedWithFewerFieldsGetsDefaults() {
        defaults.set(Data(#"[{"id":"a","preset":"telegram_bot","chatId":"1"}]"#.utf8), forKey: OutboundApiStore.destinationsKey)
        let destination = makeStore().store.destinations.first
        XCTAssertEqual(destination?.id, "a")
        XCTAssertEqual(destination?.preset, .telegramBot)
        XCTAssertEqual(destination?.chatId, "1")
        XCTAssertEqual(destination?.enabled, false)
        XCTAssertEqual(destination?.name, OutboundApiPreset.telegramBot.defaultName)
        XCTAssertEqual(destination?.minIntervalMinutes, 5)
        XCTAssertEqual(destination?.triggerMode, .always)
        XCTAssertEqual(destination?.triggerLowMgdl, 70)
        XCTAssertEqual(destination?.triggerHighMgdl, 180)
        XCTAssertEqual(destination?.refreshWindowMinutes, 15)
        XCTAssertEqual(destination?.suppressDeltaBelowMgdl, 1)
        XCTAssertEqual(destination?.staleThresholdMinutes, 10)
        XCTAssertEqual(destination?.missedThresholdMinutes, 15)
    }

    func testNewDestinationsUseTheDefaultTemplateOfTheirPreset() {
        XCTAssertEqual(OutboundApiDestination.make(preset: .telegramBot).resolvedTemplate, OutboundApiDefaults.chatTemplate)
        XCTAssertEqual(OutboundApiDestination.make(preset: .customJSON).resolvedTemplate, OutboundApiDefaults.webhookTemplate)
        var destination = OutboundApiDestination.make(preset: .telegramBot)
        destination.messageTemplate = "  "
        XCTAssertEqual(destination.resolvedTemplate, OutboundApiDefaults.chatTemplate)
    }

    // MARK: Dispatcher, Telegram

    func testTelegramSendsThenEditsThenSkipsAnUnchangedReading() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        let secrets = OutboundApiSecrets(token: token)

        transport.responses = [(200, sent77)]
        var result = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4), now: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://api.telegram.org/bot123456:ABC-def_1/sendMessage")
        XCTAssertEqual(transport.json(at: 0)["chat_id"] as? String, "42")
        XCTAssertEqual(transport.json(at: 0)["text"] as? String, "123 mg/dL \u{2198}")
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"], OutboundApiBubble(messageId: 77, sentAt: t0, mgdl: 123))
        XCTAssertEqual(store.state(id: destination.id).lastSuccessAt, t0)

        // a changed value inside the window edits the same message
        let t120 = t0.addingTimeInterval(120)
        transport.responses = [(200, sent77)]
        result = await deliver(dispatcher, destination, secrets, reading(mgdl: 130, at: 1_800_000_120), now: t120)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests[1].url?.absoluteString, "https://api.telegram.org/bot123456:ABC-def_1/editMessageText")
        XCTAssertEqual((transport.json(at: 1)["message_id"] as? NSNumber)?.int64Value, 77)
        XCTAssertEqual(transport.json(at: 1)["text"] as? String, "130 mg/dL \u{2198}")
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"], OutboundApiBubble(messageId: 77, sentAt: t120, mgdl: 130))

        // the same value again sends nothing, but the message stays fresh
        let t180 = t0.addingTimeInterval(180)
        result = await deliver(dispatcher, destination, secrets, reading(mgdl: 130, at: 1_800_000_180), now: t180)
        XCTAssertTrue(result.ok)
        XCTAssertTrue(result.suppressed)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"], OutboundApiBubble(messageId: 77, sentAt: t180, mgdl: 130))
        XCTAssertEqual(store.state(id: destination.id).lastAttemptAt, t120)
    }

    func testTelegramStartsANewMessageWhenTheOldOneCannotBeEdited() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        let secrets = OutboundApiSecrets(token: token)
        transport.responses = [(200, sent77)]
        _ = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4), now: t0)

        transport.responses = [(400, #"{"ok":false,"error_code":400,"description":"Bad Request: message to edit not found"}"#),
                               (200, #"{"ok":true,"result":{"message_id":78}}"#)]
        let t240 = t0.addingTimeInterval(240)
        let result = await deliver(dispatcher, destination, secrets, reading(mgdl: 140, at: 1_800_000_240), now: t240)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertTrue(transport.requests[1].url?.absoluteString.hasSuffix("/editMessageText") == true)
        XCTAssertTrue(transport.requests[2].url?.absoluteString.hasSuffix("/sendMessage") == true)
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"], OutboundApiBubble(messageId: 78, sentAt: t240, mgdl: 140))
    }

    func testTelegramKeepsTheMessageAfterARateLimit() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        let secrets = OutboundApiSecrets(token: token)
        transport.responses = [(200, sent77)]
        _ = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4), now: t0)

        transport.responses = [(429, #"{"ok":false,"error_code":429,"description":"Too Many Requests: retry after 5"}"#)]
        let result = await deliver(dispatcher, destination, secrets, reading(mgdl: 150, at: 1_800_000_300), now: t0.addingTimeInterval(300))
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, 429)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"]?.messageId, 77)
        XCTAssertEqual(store.state(id: destination.id).lastError, "Too Many Requests: retry after 5")
        XCTAssertEqual(store.state(id: destination.id).lastResponseCode, 429)
    }

    func testTelegramPostsAGapNoteBeforeTheNextReading() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        let secrets = OutboundApiSecrets(token: token)
        transport.responses = [(200, sent77)]
        _ = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4), now: t0)

        // twelve minutes without a reading is stale, and the message is still inside its edit window
        transport.responses = [(200, #"{"ok":true,"result":{"message_id":78}}"#), (200, #"{"ok":true,"result":{"message_id":79}}"#)]
        let later = t0.addingTimeInterval(12 * 60)
        let result = await deliver(dispatcher, destination, secrets, reading(mgdl: 130, at: 1_800_000_720), now: later, previousSeenAt: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertTrue(transport.requests[1].url?.absoluteString.hasSuffix("/sendMessage") == true)
        XCTAssertTrue((transport.json(at: 1)["text"] as? String)?.hasPrefix(OutboundApiStatus.stale.emoji + " ") == true)
        // the reading after the note is a new message, not an edit of the one above the note
        XCTAssertTrue(transport.requests[2].url?.absoluteString.hasSuffix("/sendMessage") == true)
        XCTAssertEqual(transport.json(at: 2)["text"] as? String, "130 mg/dL \u{2198}")
        XCTAssertEqual(store.state(id: destination.id).bubbles["42"]?.messageId, 79)
    }

    func testATestMessageIsNeverSkippedAndNeverGetsAGapNote() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        let secrets = OutboundApiSecrets(token: token)
        transport.responses = [(200, sent77)]
        _ = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4), now: t0)

        transport.responses = [(200, sent77)]
        let result = await deliver(dispatcher, destination, secrets, reading(mgdl: 123.4, test: true, eventId: "test-1"),
                                   now: t0.addingTimeInterval(60), previousSeenAt: t0.addingTimeInterval(-3600))
        XCTAssertTrue(result.ok)
        XCTAssertFalse(result.suppressed)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertTrue(transport.requests[1].url?.absoluteString.hasSuffix("/editMessageText") == true)
        XCTAssertNotNil(store.state(id: destination.id).bubbles["42"])
    }

    func testTelegramSendsToEveryChatAndReportsTheFirstFailure() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, _) = makeDispatcher(transport)
        var destination = telegramDestination()
        destination.chatId = "1, 2"
        transport.responses = [(200, #"{"ok":true,"result":{"message_id":5}}"#),
                               (403, #"{"ok":false,"error_code":403,"description":"Forbidden: bot was blocked by the user"}"#)]
        let result = await deliver(dispatcher, destination, OutboundApiSecrets(token: token), reading(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, 403)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.json(at: 0)["chat_id"] as? String, "1")
        XCTAssertEqual(transport.json(at: 1)["chat_id"] as? String, "2")
    }

    func testAConnectionErrorIsRecordedAndKeepsTheMessage() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = telegramDestination()
        transport.failure = URLError(.notConnectedToInternet)
        let result = await deliver(dispatcher, destination, OutboundApiSecrets(token: token), reading(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, -1)
        XCTAssertFalse((store.state(id: destination.id).lastError ?? "").isEmpty)
        XCTAssertNil(store.state(id: destination.id).bubbles["42"])
        XCTAssertNil(store.state(id: destination.id).lastSuccessAt)
    }

    // MARK: Dispatcher, webhook

    func testWebhookPostsTheStandardBodyWithHeaders() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON, messageTemplate: "{value} {unit}")
        let secrets = OutboundApiSecrets(url: "https://example.com/hook", headers: "Authorization: Bearer abc123\nX-Test: 1")
        transport.responses = [(200, "ok")]
        let result = await deliver(dispatcher, destination, secrets, reading(), now: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 1)
        let request = transport.requests[0]
        XCTAssertEqual(request.url?.absoluteString, "https://example.com/hook")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc123")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=UTF-8")
        let body = transport.json(at: 0)
        XCTAssertEqual(body["schema"] as? String, "xdrip.outbound.glucose.v1")
        XCTAssertEqual(body["message"] as? String, "123 mg/dL")
        XCTAssertEqual(body["glucose_mgdl"] as? Int, 123)
        XCTAssertEqual(body["test"] as? Bool, false)
        XCTAssertEqual(store.state(id: destination.id).lastSuccessAt, t0)
        XCTAssertEqual(store.state(id: destination.id).lastResponseCode, 200)
        XCTAssertNil(store.state(id: destination.id).lastError)
    }

    func testWebhookBodyTemplateEscapesItsValues() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, _) = makeDispatcher(transport)
        var destination = OutboundApiDestination(name: "Hook", preset: .customJSON, messageTemplate: "say \"{value}\"")
        destination.bodyTemplate = #"{"bg": {mgdl}, "text": "{message}", "arrow": "{trend_arrow}"}"#
        let result = await deliver(dispatcher, destination, OutboundApiSecrets(url: "https://example.com/hook"), reading(), now: t0)
        XCTAssertTrue(result.ok)
        let body = transport.json(at: 0)
        XCTAssertEqual(body["bg"] as? Int, 123)
        XCTAssertEqual(body["text"] as? String, "say \"123\"")
        XCTAssertEqual(body["arrow"] as? String, "\u{2198}")
        XCTAssertNil(body["schema"])
    }

    func testWebhookFailureIsRecordedWithoutTheSecrets() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        transport.responses = [(500, "bad https://example.com/hook?key=SECRET99")]
        let result = await deliver(dispatcher, destination, OutboundApiSecrets(url: "https://example.com/hook?key=SECRET99"), reading(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, 500)
        let state = store.state(id: destination.id)
        XCTAssertEqual(state.lastError, "bad ***")
        XCTAssertEqual(state.lastResponseCode, 500)
        XCTAssertEqual(state.lastAttemptAt, t0)
        XCTAssertNil(state.lastSuccessAt)
    }

    func testWebhookWithoutAValidURLSendsNothing() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, _) = makeDispatcher(transport)
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        let result = await deliver(dispatcher, destination, OutboundApiSecrets(url: ""), reading(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: InfluxDB
    // Expected values come from tools/influx_line_protocol_reference.py (a Python port of the same rules).

    private func influxReading(mgdl: Double, at seconds: Double, trend: String, slope: Double?, rawScaled: Double?) -> OutboundApiReading {
        var item = reading(mgdl: mgdl, slope: slope, trend: trend, at: seconds)
        item.rawScaled = rawScaled
        return item
    }

    private func influxDestination(mode: OutboundApiTriggerMode = .always, interval: Int = 0) -> OutboundApiDestination {
        OutboundApiDestination(name: "Influx", preset: .influxDB, minIntervalMinutes: interval, triggerMode: mode, influxDatabase: "xdrip")
    }

    private let influxSecrets = OutboundApiSecrets(url: "http://192.168.1.20:8086", username: "user", password: "p:ss")

    func testInfluxFloatValuesAreNeverIntegers() {
        XCTAssertEqual(OutboundApiInflux.float(123.4, decimals: 2), "123.4")
        XCTAssertEqual(OutboundApiInflux.float(5.0, decimals: 3), "5.0")
        XCTAssertEqual(OutboundApiInflux.float(-0.0004, decimals: 3), "0.0")
        XCTAssertEqual(OutboundApiInflux.float(0.0, decimals: 1), "0.0")
        XCTAssertEqual(OutboundApiInflux.float(6.85287, decimals: 3), "6.853")
        XCTAssertEqual(OutboundApiInflux.float(100000.0, decimals: 1), "100000.0")
        XCTAssertNil(OutboundApiInflux.float(Double.nan, decimals: 2))
        XCTAssertNil(OutboundApiInflux.float(Double.infinity, decimals: 2))
    }

    func testInfluxGlucoseLineHasTheXDripPlusFieldsAndTypes() {
        XCTAssertEqual(OutboundApiInflux.glucoseLine(influxReading(mgdl: 123.4, at: 1_800_000_000, trend: "FortyFiveDown", slope: -1.2345, rawScaled: 123000)),
                       #"glucose value_mmol=6.849,value_mgdl=123.4,direction="FortyFiveDown",filtered=123000.0,unfiltered=123000.0,rssi=100i,noise=1i,delta=-6.172 1800000000000"#)
        // an unknown trend is NONE, no raw value leaves filtered and unfiltered out, no slope leaves delta out
        XCTAssertEqual(OutboundApiInflux.glucoseLine(influxReading(mgdl: 100, at: 1_800_000_060, trend: "", slope: nil, rawScaled: nil)),
                       #"glucose value_mmol=5.55,value_mgdl=100.0,direction="NONE",rssi=100i,noise=1i 1800000060000"#)
        XCTAssertEqual(OutboundApiInflux.glucoseLine(influxReading(mgdl: 180.55, at: 1_800_000_120.4, trend: "SingleUp", slope: 0, rawScaled: 181000)),
                       #"glucose value_mmol=10.021,value_mgdl=180.55,direction="SingleUp",filtered=181000.0,unfiltered=181000.0,rssi=100i,noise=1i,delta=0.0 1800000120400"#)
        XCTAssertNil(OutboundApiInflux.glucoseLine(influxReading(mgdl: 0, at: 1_800_000_000, trend: "Flat", slope: 0.1, rawScaled: nil)))
    }

    func testInfluxMeterAndCalibrationLines() {
        let item = OutboundApiInfluxCalibration(timestamp: Date(timeIntervalSince1970: 1_800_000_030), bg: 105, slope: 0.5, intercept: 12,
                                                deviceName: "xDrip4iOS")
        XCTAssertEqual(OutboundApiInflux.meterLine(item), "meter,device=xDrip-xDrip4iOS,type=mbg mbg=105.0 1800000030000")
        XCTAssertEqual(OutboundApiInflux.calibrationLine(item),
                       "calibration,device=xDrip-xDrip4iOS,type=cal slope=2000.0,intercept=-24000.0,scale=1i 1800000030000")
        var other = item
        other.bg = 98.46
        other.deviceName = "My phone,1=x"
        XCTAssertEqual(OutboundApiInflux.meterLine(other), #"meter,device=xDrip-My\ phone\,1\=x,type=mbg mbg=98.46 1800000030000"#)
        other.deviceName = ""
        other.slope = 0.8
        other.intercept = -35.5
        XCTAssertEqual(OutboundApiInflux.calibrationLine(other),
                       "calibration,device=xDrip-iOS,type=cal slope=1250.0,intercept=44375.0,scale=1i 1800000030000")
    }

    func testInfluxCalibrationWithoutACurveOrAMeterValueGetsNoPoint() {
        var item = OutboundApiInfluxCalibration(timestamp: t0, bg: 0, slope: 0, intercept: 0, deviceName: "x")
        XCTAssertNil(OutboundApiInflux.meterLine(item))
        XCTAssertNil(OutboundApiInflux.calibrationLine(item))
        item.bg = 110
        XCTAssertNotNil(OutboundApiInflux.meterLine(item))
        XCTAssertNil(OutboundApiInflux.calibrationLine(item))
    }

    func testInfluxBodyListsReadingsThenMeterThenCalibration() {
        let readings = [influxReading(mgdl: 123.4, at: 1_800_000_000, trend: "FortyFiveDown", slope: -1.2345, rawScaled: 123000),
                        influxReading(mgdl: 100, at: 1_800_000_060, trend: "", slope: nil, rawScaled: nil)]
        let item = OutboundApiInfluxCalibration(timestamp: Date(timeIntervalSince1970: 1_800_000_030), bg: 105, slope: 0.5, intercept: 12,
                                                deviceName: "xDrip4iOS")
        let lines = OutboundApiInflux.lines(readings: readings, calibrations: [item])
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].hasSuffix(" 1800000000000"))
        XCTAssertTrue(lines[1].hasSuffix(" 1800000060000"))
        XCTAssertTrue(lines[2].hasPrefix("meter,"))
        XCTAssertTrue(lines[3].hasPrefix("calibration,"))
        XCTAssertEqual(String(decoding: OutboundApiInflux.body(readings: readings, calibrations: [item]), as: UTF8.self), lines.joined(separator: "\n"))
        XCTAssertTrue(OutboundApiInflux.body(readings: [], calibrations: []).isEmpty)
    }

    func testInfluxWriteURL() {
        XCTAssertEqual(OutboundApiInflux.writeURL(base: "http://192.168.1.20:8086", database: "xdrip", retentionPolicy: "")?.absoluteString,
                       "http://192.168.1.20:8086/write?db=xdrip&precision=ms")
        XCTAssertEqual(OutboundApiInflux.writeURL(base: "https://example.com/influx/", database: " my db ", retentionPolicy: "autogen")?.absoluteString,
                       "https://example.com/influx/write?db=my%20db&rp=autogen&precision=ms")
        XCTAssertEqual(OutboundApiInflux.writeURL(base: "https://example.com/influx/write", database: "x", retentionPolicy: "a b")?.absoluteString,
                       "https://example.com/influx/write?db=x&rp=a%20b&precision=ms")
        XCTAssertNil(OutboundApiInflux.writeURL(base: "example.com", database: "x", retentionPolicy: ""))
        XCTAssertNil(OutboundApiInflux.writeURL(base: "http://example.com", database: "  ", retentionPolicy: ""))
    }

    func testInfluxBasicAuthorization() {
        XCTAssertEqual(OutboundApiInflux.basicAuthorization(username: "user", password: "p:ss"), "Basic dXNlcjpwOnNz")
        XCTAssertNil(OutboundApiInflux.basicAuthorization(username: "  ", password: "x"))
    }

    func testInfluxRequestSendsLineProtocolWithBasicAuthAndLetsAHeaderOverrideIt() throws {
        let url = try XCTUnwrap(URL(string: "http://192.168.1.20:8086/write?db=xdrip&precision=ms"))
        let request = OutboundApiRequestBuilder.influxRequest(url: url, username: "user", password: "p:ss",
                                                              headers: "X-Test: 1\nContent-Type: application/json", body: Data("a".utf8))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=UTF-8")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic dXNlcjpwOnNz")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(request.httpBody, Data("a".utf8))
        let token = OutboundApiRequestBuilder.influxRequest(url: url, username: "user", password: "p", headers: "Authorization: Token abc123", body: Data())
        XCTAssertEqual(token.value(forHTTPHeaderField: "Authorization"), "Token abc123")
        let anonymous = OutboundApiRequestBuilder.influxRequest(url: url, username: "", password: "", headers: "", body: Data())
        XCTAssertNil(anonymous.value(forHTTPHeaderField: "Authorization"))
    }

    func testInfluxResponses() {
        XCTAssertEqual(OutboundApiResponseParser.influx(statusCode: 204, body: Data()),
                       OutboundApiResponse(code: 204, ok: true, retryable: false, error: nil, messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.influx(statusCode: 401, body: Data(#"{"error":"authorization failed"}"#.utf8)),
                       OutboundApiResponse(code: 401, ok: false, retryable: false, error: "authorization failed", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.influx(statusCode: 404, body: Data(#"{"error":"database not found: \"x\""}"#.utf8)),
                       OutboundApiResponse(code: 404, ok: false, retryable: false, error: #"database not found: "x""#, messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.influx(statusCode: 502, body: Data("Bad Gateway".utf8)),
                       OutboundApiResponse(code: 502, ok: false, retryable: true, error: "Bad Gateway", messageId: nil))
        XCTAssertEqual(OutboundApiResponseParser.influx(statusCode: 500, body: Data()),
                       OutboundApiResponse(code: 500, ok: false, retryable: true, error: "HTTP 500", messageId: nil))
    }

    func testInfluxWritesAreFinishedWhenAcceptedOrRefusedForGood() {
        XCTAssertTrue(OutboundApiInflux.writeIsFinished(code: 204, ok: true))
        XCTAssertTrue(OutboundApiInflux.writeIsFinished(code: 400, ok: false))
        for code in [-1, 401, 403, 404, 429, 500, 503] {
            XCTAssertFalse(OutboundApiInflux.writeIsFinished(code: code, ok: false), "code \(code)")
        }
    }

    func testInfluxConfigurationIssues() {
        let destination = influxDestination()
        XCTAssertNil(OutboundApiValidation.issue(for: destination, secrets: influxSecrets))
        XCTAssertEqual(OutboundApiValidation.issue(for: destination, secrets: OutboundApiSecrets()), .missingURL)
        XCTAssertEqual(OutboundApiValidation.issue(for: destination, secrets: OutboundApiSecrets(url: "192.168.1.20:8086")), .invalidURL)
        var noDatabase = destination
        noDatabase.influxDatabase = "  "
        XCTAssertEqual(OutboundApiValidation.issue(for: noDatabase, secrets: influxSecrets), .missingDatabase)
    }

    func testANewInfluxDestinationWritesEveryReadingAndHasNoTemplate() {
        let destination = OutboundApiDestination.make(preset: .influxDB)
        XCTAssertEqual(destination.minIntervalMinutes, 0)
        XCTAssertEqual(destination.resolvedTemplate, "")
        XCTAssertEqual(destination.resolvedName, OutboundApiPreset.influxDB.defaultName)
        XCTAssertEqual(OutboundApiDestination.make(preset: .customJSON).minIntervalMinutes, OutboundApiDefaults.minIntervalMinutes)
    }

    func testInfluxSecretsAndStateSurviveOlderStoredValues() throws {
        let secrets = try JSONDecoder().decode(OutboundApiSecrets.self, from: Data(#"{"token":"t","url":"u"}"#.utf8))
        XCTAssertEqual(secrets, OutboundApiSecrets(token: "t", url: "u"))
        XCTAssertTrue(OutboundApiSecrets().isEmpty)
        XCTAssertFalse(OutboundApiSecrets(password: "x").isEmpty)
        let destination = try JSONDecoder().decode(OutboundApiDestination.self, from: Data(#"{"id":"a","preset":"custom_json","name":"Hook"}"#.utf8))
        XCTAssertEqual(destination.influxDatabase, "")
        XCTAssertEqual(destination.influxRetentionPolicy, "")
        let state = try JSONDecoder().decode(OutboundApiDestinationState.self, from: Data("{}".utf8))
        XCTAssertNil(state.influxWrittenUntil)
        XCTAssertNil(state.influxCalibrationsUntil)
    }

    func testRedactionHidesTheInfluxUserNameAndPassword() {
        let hidden = OutboundApiRedactor.hiddenValues(for: influxSecrets)
        XCTAssertEqual(OutboundApiRedactor.redact("bad user for http://192.168.1.20:8086 and p:ss", secrets: hidden), "bad *** for *** and ***")
    }

    func testInfluxDestinationIsReadyOnlyWhenComplete() {
        let (store, _) = makeStore()
        let complete = influxDestination()
        store.upsert(complete, secrets: influxSecrets)
        var incomplete = influxDestination()
        incomplete.influxDatabase = ""
        store.upsert(incomplete, secrets: influxSecrets)
        XCTAssertEqual(store.readyDestinations().map { $0.destination.id }, [complete.id])
    }

    // MARK: InfluxDB batch

    private func earlierReadings() -> [OutboundApiReading] {
        (0...10).map { reading(mgdl: 100 + Double($0), slope: nil, at: 1_800_000_000 + 60 * Double($0)) }
    }

    private func selected(_ destination: OutboundApiDestination, earlier: [OutboundApiReading], newestAt: Double = 1_800_000_600,
                          cursor: Double?, now: Double = 1_800_000_610, throttle: Bool = false) -> [Int] {
        let newest = reading(mgdl: 120, slope: nil, at: newestAt)
        return OutboundApiInfluxBatchPlanner.select(newest: newest, earlier: earlier, destination: destination,
                                                    cursor: cursor.map { Date(timeIntervalSince1970: $0) },
                                                    now: Date(timeIntervalSince1970: now), powerSavingThrottle: throttle)
            .map { Int($0.timestamp.timeIntervalSince1970) }
    }

    func testInfluxBatchWithoutACursorIsTheNewestReadingOnly() {
        XCTAssertEqual(selected(influxDestination(), earlier: earlierReadings(), cursor: nil), [1_800_000_600])
    }

    func testInfluxBatchCarriesEveryReadingAfterTheCursor() {
        XCTAssertEqual(selected(influxDestination(), earlier: earlierReadings(), cursor: 1_800_000_120),
                       [1_800_000_180, 1_800_000_240, 1_800_000_300, 1_800_000_360, 1_800_000_420, 1_800_000_480, 1_800_000_540, 1_800_000_600])
    }

    func testInfluxBatchThinsEarlierReadingsByTheInterval() {
        XCTAssertEqual(selected(influxDestination(interval: 5), earlier: earlierReadings(), cursor: 1_800_000_120), [1_800_000_420, 1_800_000_600])
        XCTAssertEqual(selected(influxDestination(), earlier: earlierReadings(), cursor: 1_800_000_120, throttle: true), [1_800_000_420, 1_800_000_600])
    }

    func testInfluxBatchAppliesTheTriggerToEarlierReadingsButAlwaysKeepsTheNewestOne() {
        let high = (0...9).map { reading(mgdl: 170 + Double($0) * 2, slope: nil, at: 1_800_000_000 + 60 * Double($0)) }
        XCTAssertEqual(selected(influxDestination(mode: .atOrAbove), earlier: high, cursor: 1_800_000_060),
                       [1_800_000_300, 1_800_000_360, 1_800_000_420, 1_800_000_480, 1_800_000_540, 1_800_000_600])
    }

    func testInfluxBatchDoesNotGoBackFurtherThanTheBackfillWindow() {
        let earlier = [reading(mgdl: 110, slope: nil, at: 1_800_003_600), reading(mgdl: 111, slope: nil, at: 1_800_004_000),
                       reading(mgdl: 112, slope: nil, at: 1_800_080_000)]
        XCTAssertEqual(selected(influxDestination(), earlier: earlier, newestAt: 1_800_090_000, cursor: 1_800_000_000, now: 1_800_090_010),
                       [1_800_004_000, 1_800_080_000, 1_800_090_000])
    }

    func testInfluxBatchIsCappedAtTheNewestReadings() {
        let many = (0..<1600).map { reading(mgdl: 100, slope: nil, at: 1_800_000_000 + 10 * Double($0 + 1)) }
        let result = selected(influxDestination(), earlier: many, newestAt: 1_800_020_000, cursor: 1_800_000_000, now: 1_800_020_010)
        XCTAssertEqual(result.count, OutboundApiDefaults.influxMaxReadings)
        XCTAssertEqual(result.last, 1_800_020_000)
    }

    // MARK: Dispatcher, InfluxDB

    private func influxBatch() -> OutboundApiInfluxBatch {
        OutboundApiInfluxBatch(
            readings: [influxReading(mgdl: 123.4, at: 1_800_000_000, trend: "FortyFiveDown", slope: -1.2345, rawScaled: 123000),
                       influxReading(mgdl: 100, at: 1_800_000_060, trend: "", slope: nil, rawScaled: nil)],
            calibrations: [OutboundApiInfluxCalibration(timestamp: Date(timeIntervalSince1970: 1_800_000_030), bg: 105, slope: 0.5,
                                                        intercept: 12, deviceName: "xDrip4iOS")])
    }

    func testInfluxWritesTheBatchAndMovesBothCursors() async throws {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = influxDestination()
        let batch = influxBatch()
        transport.responses = [(204, "")]
        var secrets = influxSecrets
        secrets.headers = "X-Test: 1"
        let result = await dispatcher.deliver(destination: destination, secrets: secrets, reading: batch.readings[1], influx: batch,
                                              previousSeenAt: nil, now: t0, formatTime: { _ in "T" })
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 1)
        let request = transport.requests[0]
        XCTAssertEqual(request.url?.absoluteString, "http://192.168.1.20:8086/write?db=xdrip&precision=ms")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic dXNlcjpwOnNz")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=UTF-8")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertEqual(body, [
            #"glucose value_mmol=6.849,value_mgdl=123.4,direction="FortyFiveDown",filtered=123000.0,unfiltered=123000.0,rssi=100i,noise=1i,delta=-6.172 1800000000000"#,
            #"glucose value_mmol=5.55,value_mgdl=100.0,direction="NONE",rssi=100i,noise=1i 1800000060000"#,
            "meter,device=xDrip-xDrip4iOS,type=mbg mbg=105.0 1800000030000",
            "calibration,device=xDrip-xDrip4iOS,type=cal slope=2000.0,intercept=-24000.0,scale=1i 1800000030000"
        ].joined(separator: "\n"))
        let state = store.state(id: destination.id)
        XCTAssertEqual(state.influxWrittenUntil, Date(timeIntervalSince1970: 1_800_000_060))
        XCTAssertEqual(state.influxCalibrationsUntil, Date(timeIntervalSince1970: 1_800_000_030))
        XCTAssertEqual(state.lastSuccessAt, t0)
        XCTAssertEqual(state.lastResponseCode, 204)
        XCTAssertNil(state.lastError)
    }

    func testInfluxWithoutABatchWritesTheSingleReading() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, _) = makeDispatcher(transport)
        transport.responses = [(204, "")]
        let single = influxReading(mgdl: 150, at: 1_800_003_600, trend: "Flat", slope: 0.5, rawScaled: nil)
        let result = await deliver(dispatcher, influxDestination(), influxSecrets, single, now: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(String(decoding: transport.requests[0].httpBody ?? Data(), as: UTF8.self),
                       #"glucose value_mmol=8.325,value_mgdl=150.0,direction="Flat",rssi=100i,noise=1i,delta=2.5 1800003600000"#)
    }

    func testInfluxKeepsTheCursorsWhenTheServerCannotTakeTheWrite() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = influxDestination()
        let batch = influxBatch()
        for response in [(401, #"{"error":"authorization failed"}"#), (404, #"{"error":"database not found"}"#), (429, ""), (503, "down")] {
            transport.responses = [response]
            let result = await dispatcher.deliver(destination: destination, secrets: influxSecrets, reading: batch.readings[1], influx: batch,
                                                  previousSeenAt: nil, now: t0, formatTime: { _ in "T" })
            XCTAssertFalse(result.ok)
            XCTAssertNil(store.state(id: destination.id).influxWrittenUntil, "code \(response.0)")
        }
        transport.failure = URLError(.notConnectedToInternet)
        let offline = await dispatcher.deliver(destination: destination, secrets: influxSecrets, reading: batch.readings[1], influx: batch,
                                               previousSeenAt: nil, now: t0, formatTime: { _ in "T" })
        XCTAssertFalse(offline.ok)
        XCTAssertEqual(offline.code, -1)
        XCTAssertNil(store.state(id: destination.id).influxWrittenUntil)
        XCTAssertNil(store.state(id: destination.id).influxCalibrationsUntil)
        XCTAssertNotNil(store.state(id: destination.id).lastError)
    }

    func testInfluxGivesUpOnPointsTheServerRefusesWith400() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = influxDestination()
        let batch = influxBatch()
        transport.responses = [(400, #"{"error":"partial write: field type conflict: input field \"rssi\" on measurement \"glucose\" is type integer, already exists as type float dropped=1"}"#)]
        let result = await dispatcher.deliver(destination: destination, secrets: influxSecrets, reading: batch.readings[1], influx: batch,
                                              previousSeenAt: nil, now: t0, formatTime: { _ in "T" })
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, 400)
        let state = store.state(id: destination.id)
        XCTAssertEqual(state.influxWrittenUntil, Date(timeIntervalSince1970: 1_800_000_060))
        XCTAssertTrue(state.lastError?.hasPrefix("partial write: field type conflict") == true)
    }

    func testInfluxTestWriteDoesNotMoveTheCursor() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = influxDestination()
        transport.responses = [(204, "")]
        let test = reading(mgdl: 120, slope: nil, test: true, at: 1_800_000_000)
        let result = await deliver(dispatcher, destination, influxSecrets, test, now: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertNil(store.state(id: destination.id).influxWrittenUntil)
        XCTAssertEqual(store.state(id: destination.id).lastSuccessAt, t0)
    }

    func testInfluxErrorIsRecordedWithoutTheCredentials() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, store) = makeDispatcher(transport)
        let destination = influxDestination()
        transport.responses = [(401, #"{"error":"unable to parse for user p:ss at http://192.168.1.20:8086"}"#)]
        let result = await deliver(dispatcher, destination, influxSecrets, reading(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(store.state(id: destination.id).lastError, "unable to parse for *** *** at ***")
    }

    func testInfluxWithoutADatabaseOrAnAddressSendsNothing() async {
        let transport = FakeOutboundTransport()
        let (dispatcher, _) = makeDispatcher(transport)
        var destination = influxDestination()
        destination.influxDatabase = ""
        let noDatabase = await deliver(dispatcher, destination, influxSecrets, reading(), now: t0)
        XCTAssertFalse(noDatabase.ok)
        let noAddress = await deliver(dispatcher, influxDestination(), OutboundApiSecrets(), reading(), now: t0)
        XCTAssertFalse(noAddress.ok)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}

// MARK: - Alarm escalation (xDrip+ Emergency Assist)

@MainActor private final class FakeEscalationLocator: AlarmEscalationLocating {
    var place: AlarmEscalationLocation?
    private(set) var calls = 0

    func locate(now: Date) async -> AlarmEscalationLocation? {
        calls += 1
        return place
    }
}

/// The expected values come from `tools/alarm_escalation_reference.py`, a Python port of the policy and
/// the message written from the xDrip+ original (`eassist/`), not from reading the Swift.
@MainActor final class AlarmEscalationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let token = "123456:ABC-def_1"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "AlarmEscalationTests")!
        defaults.removePersistentDomain(forName: "AlarmEscalationTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "AlarmEscalationTests")
    }

    // MARK: Helpers

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func allOn() -> AlarmEscalationSettings {
        var settings = AlarmEscalationSettings()
        settings.enabled = true
        settings.lowestEnabled = true
        settings.lowEnabled = true
        settings.highEnabled = true
        return settings
    }

    /// Every given alarm started at `t0`.
    private func makeState(_ kinds: [AlertKind], sent: [AlarmEscalationGroup: Date] = [:], attempt: [AlarmEscalationGroup: Date] = [:]) -> AlarmEscalationState {
        var state = AlarmEscalationState()
        for kind in kinds { AlarmEscalationPolicy.noteRaised(&state, kind: kind, at: t0) }
        for (group, date) in sent { state.lastSentAt[group.rawValue] = date }
        for (group, date) in attempt { state.lastAttemptAt[group.rawValue] = date }
        return state
    }

    private func reading(mgdl: Double = 54.4, trend: String = "SingleDown", isMmol: Bool = false, at seconds: Double = 1_800_000_000) -> OutboundApiReading {
        let timestamp = Date(timeIntervalSince1970: seconds)
        var reading = OutboundApiReading(eventId: "", sensorId: "S1", timestamp: timestamp, mgdl: mgdl, slopeMgdlPerMinute: -1,
                                         trendName: trend, isMmol: isMmol, test: false)
        reading.eventId = OutboundApiReading.makeEventId(sensorId: "S1", timeMillis: reading.timeMillis, mgdl: reading.roundedMgdl)
        return reading
    }

    private func place(address: String? = "5 Main Street, Springfield", accuracy: Double? = 19.6, age: TimeInterval = 60) -> AlarmEscalationLocation {
        AlarmEscalationLocation(latitude: 50.4501, longitude: 30.5234, accuracy: accuracy, date: t0.addingTimeInterval(-age), address: address)
    }

    // MARK: Settings

    func testSettingsStartOffWithTheXDripPlusTimes() {
        let settings = AlarmEscalationSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertFalse(settings.includeLocation)
        XCTAssertEqual(settings.minutes(for: .lowestNotAcknowledged), 60)
        XCTAssertEqual(settings.minutes(for: .lowNotAcknowledged), 60)
        XCTAssertEqual(settings.minutes(for: .highNotAcknowledged), 240)
        XCTAssertNil(settings.minutes(for: .testing))
        XCTAssertFalse(settings.isEnabled(.requestedAssistance))
    }

    func testSettingsAreClampedWhenRead() throws {
        let json = #"{"enabled":true,"lowMinutes":1,"lowestMinutes":9999,"highMinutes":9999}"#
        let settings = try JSONDecoder().decode(AlarmEscalationSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.lowMinutes, 5)
        XCTAssertEqual(settings.lowestMinutes, 360)
        XCTAssertEqual(settings.highMinutes, 720)
        // a field a later version adds, or a missing one, falls back to its default
        XCTAssertTrue(settings.lowEnabled)
        XCTAssertFalse(settings.highEnabled)
    }

    func testTheNameFallsBackToXDripPlusNameNotSet() {
        var settings = AlarmEscalationSettings()
        settings.userName = "  Anna "
        XCTAssertEqual(settings.resolvedName, "Anna")
        settings.userName = "   "
        XCTAssertEqual(settings.resolvedName, AlarmEscalationTexts.text("nameNotSet", "Name not set"))
    }

    // MARK: Episodes

    func testARaiseKeepsTheFirstStartAndTheLatestRaise() {
        var state = AlarmEscalationState()
        AlarmEscalationPolicy.noteRaised(&state, kind: .low, at: at(0))
        AlarmEscalationPolicy.noteRaised(&state, kind: .low, at: at(300))
        XCTAssertEqual(state.episodes["1"]?.startedAt, at(0))
        XCTAssertEqual(state.episodes["1"]?.lastRaisedAt, at(300))
        // only glucose alarms can escalate
        AlarmEscalationPolicy.noteRaised(&state, kind: .fastdrop, at: at(0))
        AlarmEscalationPolicy.noteRaised(&state, kind: .missedreading, at: at(0))
        XCTAssertEqual(state.episodes.count, 1)
    }

    func testAnAnswerClosesTheEpisodesItNames() {
        var state = makeState([.verylow, .low, .high])
        AlarmEscalationPolicy.acknowledge(&state, kinds: AlarmEscalationGroup.low.alertKinds, at: at(10))
        XCTAssertEqual(Set(state.episodes.keys), ["2"])
        XCTAssertEqual(state.lastAcknowledgedAt, at(10))
        AlarmEscalationPolicy.acknowledge(&state, kinds: nil, at: at(20))
        XCTAssertTrue(state.episodes.isEmpty)
        XCTAssertEqual(state.lastAcknowledgedAt, at(20))
    }

    func testAConditionThatEndedClosesItsEpisode() {
        var state = makeState([.low, .high])
        AlarmEscalationPolicy.noteConditionEnded(&state, kind: .low)
        XCTAssertEqual(Set(state.episodes.keys), ["2"])
    }

    func testGlucoseLeavingTheZoneClosesTheEpisodeWithTheMargin() {
        func kept(_ kind: AlertKind, _ value: Double, thresholds: [Int: Double] = [0: 55, 1: 70, 2: 180, 3: 250]) -> Bool {
            var state = makeState([kind])
            AlarmEscalationPolicy.reconcile(&state, valueMgDl: value, thresholds: thresholds)
            return state.episodes[String(kind.rawValue)] != nil
        }
        XCTAssertTrue(kept(.low, 78.9))
        XCTAssertFalse(kept(.low, 79.0))
        XCTAssertTrue(kept(.high, 171.1))
        XCTAssertFalse(kept(.high, 171.0))
        XCTAssertTrue(kept(.verylow, 63.9))
        XCTAssertFalse(kept(.verylow, 64.0))
        // an alarm that is off has no threshold: nothing waits for an answer
        XCTAssertFalse(kept(.low, 60, thresholds: [2: 180]))
    }

    // MARK: When a message is due

    func testALowAlarmIsDueAfterTheMinutesSet() {
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.low]), settings: allOn(), now: at(3599)))
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.low]), settings: allOn(), now: at(3600)),
                       AlarmEscalationDue(reason: .lowNotAcknowledged, startedAt: t0))
    }

    func testTheLowestAlarmIsLookedAtBeforeTheLowOne() {
        var settings = allOn()
        settings.lowMinutes = 30
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.verylow]), settings: settings, now: at(1800))?.reason, .lowNotAcknowledged)
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.verylow]), settings: settings, now: at(3600))?.reason, .lowestNotAcknowledged)
        settings.lowestEnabled = false
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.verylow]), settings: settings, now: at(3600))?.reason, .lowNotAcknowledged)
    }

    func testAHighAlarmWaitsFourHoursByDefault() {
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.high]), settings: allOn(), now: at(14399)))
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.veryhigh]), settings: allOn(), now: at(14400)),
                       AlarmEscalationDue(reason: .highNotAcknowledged, startedAt: t0))
    }

    func testNothingIsDueWhileTheFeatureOrTheReasonIsOff() {
        var off = allOn()
        off.enabled = false
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.low]), settings: off, now: at(7200)))
        var noLow = allOn()
        noLow.lowEnabled = false
        noLow.lowestEnabled = false
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.low]), settings: noLow, now: at(7200)))
    }

    func testAMessageComesAtMostOnceInThreeHoursPerDirection() {
        let now = at(20_000)
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.low], sent: [.low: now.addingTimeInterval(-10_799)]), settings: allOn(), now: now))
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.low], sent: [.low: now.addingTimeInterval(-10_800)]), settings: allOn(), now: now)?.reason,
                       .lowNotAcknowledged)
        // a low message does not hold back a high one
        XCTAssertEqual(AlarmEscalationPolicy.due(state: makeState([.high], sent: [.low: now.addingTimeInterval(-100)]), settings: allOn(), now: now)?.reason,
                       .highNotAcknowledged)
    }

    func testAFailedSendIsTriedAgainAfterFiveMinutes() {
        let now = at(20_000)
        XCTAssertNil(AlarmEscalationPolicy.due(state: makeState([.low], attempt: [.low: now.addingTimeInterval(-299)]), settings: allOn(), now: now))
        XCTAssertNotNil(AlarmEscalationPolicy.due(state: makeState([.low], attempt: [.low: now.addingTimeInterval(-300)]), settings: allOn(), now: now))
    }

    func testOnlyADeliveredMessageStartsTheThreeHourLimit() {
        var state = AlarmEscalationState()
        AlarmEscalationPolicy.record(&state, reason: .lowNotAcknowledged, delivered: 0, total: 2, error: "x", at: t0)
        XCTAssertTrue(state.lastSentAt.isEmpty)
        XCTAssertEqual(state.lastOutcome, AlarmEscalationOutcome(reason: .lowNotAcknowledged, at: t0, delivered: 0, total: 2, error: "x"))
        AlarmEscalationPolicy.record(&state, reason: .highNotAcknowledged, delivered: 1, total: 2, error: nil, at: at(5))
        XCTAssertEqual(state.lastSentAt, ["high": at(5)])
        // a test message belongs to no direction
        AlarmEscalationPolicy.record(&state, reason: .testing, delivered: 1, total: 1, error: nil, at: at(9))
        XCTAssertEqual(state.lastSentAt, ["high": at(5)])
    }

    // MARK: Store

    func testTheStoreIgnoresAlarmsWhileTheFeatureIsOff() {
        let store = AlarmEscalationStore(defaults: defaults)
        store.noteRaised(kind: .low, at: t0)
        XCTAssertTrue(store.state.episodes.isEmpty)
        store.updateSettings { $0.enabled = true }
        store.noteRaised(kind: .low, at: t0)
        store.noteRaised(kind: .high, at: t0)
        XCTAssertEqual(Set(store.state.episodes.keys), ["1", "2"])
        // an answer to a low alarm answers the very low one too, not the high one
        store.noteRaised(kind: .verylow, at: t0)
        store.acknowledge(alertKind: .low, at: at(1))
        XCTAssertEqual(Set(store.state.episodes.keys), ["2"])
        // switching it off forgets what waited, so that switching on later cannot send an old alarm
        store.updateSettings { $0.enabled = false }
        XCTAssertTrue(store.state.episodes.isEmpty)
    }

    func testTheStoreKeepsSettingsAndStateAcrossInstances() {
        let first = AlarmEscalationStore(defaults: defaults)
        first.updateSettings {
            $0.enabled = true
            $0.userName = "Anna"
            $0.highMinutes = 90
        }
        first.noteRaised(kind: .low, at: t0)
        let second = AlarmEscalationStore(defaults: defaults)
        XCTAssertEqual(second.settings.userName, "Anna")
        XCTAssertEqual(second.settings.highMinutes, 90)
        XCTAssertEqual(second.state.episodes["1"]?.startedAt, t0)
        second.lastLocation = place()
        XCTAssertEqual(first.lastLocation, place())
    }

    // MARK: Message

    func testTheLocationTexts() {
        XCTAssertEqual(place().mapURL, "https://maps.google.com/?q=50.450100,30.523400")
        XCTAssertEqual(place().gpsText, "GPS: 50.450100,30.523400 (+/- 20m)")
        XCTAssertEqual(place(accuracy: nil).gpsText, "GPS: 50.450100,30.523400")
        XCTAssertEqual(place().placeText, "5 Main Street, Springfield")
        XCTAssertEqual(place(address: " ", accuracy: nil).placeText, "GPS: 50.450100,30.523400")
        XCTAssertEqual(AlarmEscalationLocation.addressLine(subThoroughfare: "5", thoroughfare: "Main Street", locality: "Springfield"),
                       "5 Main Street, Springfield")
        XCTAssertEqual(AlarmEscalationLocation.addressLine(subThoroughfare: nil, thoroughfare: "Main Street", locality: nil), "Main Street")
        XCTAssertNil(AlarmEscalationLocation.addressLine(subThoroughfare: "", thoroughfare: " ", locality: ""))
    }

    func testTheGlucoseSummary() {
        let clock: (Date) -> String = { _ in "14:05" }
        XCTAssertEqual(AlarmEscalationMessage.glucoseSummary(reading: reading(), now: at(120), clock: clock), "(glucose 54 mg/dL \u{2193})")
        XCTAssertEqual(AlarmEscalationMessage.glucoseSummary(reading: reading(), now: at(601), clock: clock), "(glucose 54 mg/dL \u{2193} at 14:05)")
        XCTAssertEqual(AlarmEscalationMessage.glucoseSummary(reading: reading(trend: "", isMmol: true), now: at(0), clock: clock), "(glucose 3.0 mmol/L)")
        XCTAssertEqual(AlarmEscalationMessage.glucoseSummary(reading: nil, now: at(0), clock: clock), "")
        XCTAssertEqual(AlarmEscalationMessage.glucoseSummary(reading: reading(mgdl: 0), now: at(0), clock: clock), "")
    }

    func testTheMessage() {
        let clock: (Date) -> String = { _ in "14:05" }
        let summary = AlarmEscalationMessage.glucoseSummary(reading: reading(), now: t0, clock: clock)
        XCTAssertEqual(AlarmEscalationMessage.compose(reason: .lowNotAcknowledged, userName: "Anna", durationText: "1 hour", location: place(),
                                                      glucoseSummary: summary, appName: "xDrip4iOS", now: t0, clock: clock),
                       "Anna did not acknowledge a low glucose alert for 1 hour near 5 Main Street, Springfield "
                       + "https://maps.google.com/?q=50.450100,30.523400 (glucose 54 mg/dL \u{2193}) automatic message from xDrip4iOS")
        // no address, and a place seen more than ten minutes ago is dated
        XCTAssertEqual(AlarmEscalationMessage.compose(reason: .lowNotAcknowledged, userName: "Anna", durationText: "1 hour",
                                                      location: place(address: nil, age: 601), glucoseSummary: "", appName: "xDrip4iOS", now: t0, clock: clock),
                       "Anna did not acknowledge a low glucose alert for 1 hour near GPS: 50.450100,30.523400 (+/- 20m) (location of 14:05) "
                       + "https://maps.google.com/?q=50.450100,30.523400 automatic message from xDrip4iOS")
        // nothing known but the reason
        XCTAssertEqual(AlarmEscalationMessage.compose(reason: .lowNotAcknowledged, userName: "Anna", durationText: "1 hour", location: nil,
                                                      glucoseSummary: "", appName: "xDrip4iOS", now: t0, clock: clock),
                       "Anna did not acknowledge a low glucose alert for 1 hour automatic message from xDrip4iOS")
    }

    func testTheReasonTextsNameThePerson() {
        for reason in AlarmEscalationReason.allCases {
            XCTAssertTrue(AlarmEscalationMessage.reasonText(reason, userName: "Anna", durationText: "5 minutes").contains("Anna"), reason.rawValue)
        }
        XCTAssertTrue(AlarmEscalationMessage.reasonText(.highNotAcknowledged, userName: "Anna", durationText: "5 minutes").contains("5 minutes"))
        XCTAssertFalse(AlarmEscalationMessage.durationText(seconds: 3600).isEmpty)
    }

    // MARK: Webhook body and destinations

    private func escalation(test: Bool = false) -> OutboundApiEscalation {
        OutboundApiEscalation(reason: .lowNotAcknowledged, userName: "Anna", startedAt: at(-3600), unacknowledgedSeconds: 3600, message: "the text",
                              reading: reading(), location: place(), test: test, eventId: "escalation:x:1", createdAt: t0)
    }

    func testTheWebhookBody() throws {
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        let data = OutboundApiRequestBuilder.escalationBody(destination: destination, escalation: escalation())
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["schema"] as? String, "xdrip.outbound.escalation.v1")
        XCTAssertEqual(body["type"] as? String, "escalation")
        XCTAssertEqual(body["reason"] as? String, "did_not_acknowledge_low_alert")
        XCTAssertEqual(body["user_name"] as? String, "Anna")
        XCTAssertEqual(body["unacknowledged_seconds"] as? Int, 3600)
        XCTAssertEqual(body["started_at"] as? Int64, 1_799_996_400_000)
        XCTAssertEqual(body["timestamp"] as? Int64, 1_800_000_000_000)
        XCTAssertEqual(body["message"] as? String, "the text")
        XCTAssertEqual(body["test"] as? Bool, false)
        XCTAssertEqual(body["glucose_mgdl"] as? Int, 54)
        XCTAssertEqual(body["trend_arrow"] as? String, "\u{2193}")
        XCTAssertEqual(body["latitude"] as? Double, 50.4501)
        XCTAssertEqual(body["longitude"] as? Double, 30.5234)
        XCTAssertEqual(body["accuracy_m"] as? Double, 19.6)
        XCTAssertEqual(body["map_url"] as? String, "https://maps.google.com/?q=50.450100,30.523400")
        XCTAssertEqual(body["address"] as? String, "5 Main Street, Springfield")
        // without a reading or a place those fields are left out
        var bare = escalation()
        bare.reading = nil
        bare.location = nil
        bare.startedAt = nil
        let bareBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: OutboundApiRequestBuilder.escalationBody(destination: destination, escalation: bare)) as? [String: Any])
        XCTAssertNil(bareBody["glucose_mgdl"])
        XCTAssertNil(bareBody["latitude"])
        XCTAssertNil(bareBody["started_at"])
    }

    func testOnlyCompleteDestinationsSetToGetEscalationsAreReturned() {
        let secrets = OutboundApiMemorySecretStore()
        let store = OutboundApiStore(defaults: defaults, secretStore: secrets)
        var forEscalation = OutboundApiDestination(name: "Family", preset: .telegramBot, chatId: "42")
        forEscalation.enabled = false          // off for readings, still gets escalations
        forEscalation.receivesEscalations = true
        let notChosen = OutboundApiDestination(name: "Readings", preset: .telegramBot, chatId: "43")
        var incomplete = OutboundApiDestination(name: "No token", preset: .telegramBot, chatId: "44")
        incomplete.receivesEscalations = true
        store.upsert(forEscalation, secrets: OutboundApiSecrets(token: token))
        store.upsert(notChosen, secrets: OutboundApiSecrets(token: token))
        store.upsert(incomplete, secrets: OutboundApiSecrets())
        XCTAssertEqual(store.escalationDestinations().map { $0.destination.id }, [forEscalation.id])
        XCTAssertEqual(store.readyDestinations().map { $0.destination.id }, [notChosen.id])
        // an older saved destination has no such field and gets no escalations
        let old = try? JSONDecoder().decode(OutboundApiDestination.self, from: Data(#"{"id":"a","name":"Old","preset":"telegram_bot"}"#.utf8))
        XCTAssertEqual(old?.receivesEscalations, false)
    }

    /// The InfluxDB destination (xDrip+ port) and the alarm escalation (xDrip+ port) were written on separate branches: a database
    /// holds readings, not messages, so it is never offered an escalation even when the switch was stored as on.
    func testAnInfluxDatabaseIsNeverOfferedAnEscalation() async {
        let transport = FakeOutboundTransport()
        let store = OutboundApiStore(defaults: defaults, secretStore: OutboundApiMemorySecretStore())
        var database = OutboundApiDestination(name: "Grafana", preset: .influxDB, influxDatabase: "xdrip")
        database.receivesEscalations = true
        let secrets = OutboundApiSecrets(url: "http://192.168.1.20:8086")
        store.upsert(database, secrets: secrets)
        XCTAssertNil(OutboundApiValidation.issue(for: database, secrets: secrets))
        XCTAssertTrue(store.escalationDestinations().isEmpty)
        let dispatcher = OutboundApiDispatcher(store: store, transport: transport)
        let result = await dispatcher.deliverEscalation(destination: database, secrets: secrets, escalation: escalation(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testTelegramGetsOneNewMessagePerChatAndTheStateIsKeptApart() async {
        let transport = FakeOutboundTransport()
        let store = OutboundApiStore(defaults: defaults, secretStore: OutboundApiMemorySecretStore())
        let dispatcher = OutboundApiDispatcher(store: store, transport: transport)
        var destination = OutboundApiDestination(name: "Family", preset: .telegramBot, chatId: "1, 2")
        destination.receivesEscalations = true
        transport.responses = [(200, #"{"ok":true,"result":{"message_id":5}}"#), (200, #"{"ok":true,"result":{"message_id":6}}"#)]
        let result = await dispatcher.deliverEscalation(destination: destination, secrets: OutboundApiSecrets(token: token), escalation: escalation(), now: t0)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://api.telegram.org/bot" + token + "/sendMessage")
        XCTAssertEqual(transport.json(at: 0)["chat_id"] as? String, "1")
        XCTAssertEqual(transport.json(at: 0)["text"] as? String, "the text")
        XCTAssertEqual(transport.json(at: 1)["chat_id"] as? String, "2")
        let state = store.state(id: destination.id)
        XCTAssertEqual(state.lastEscalationAt, t0)
        XCTAssertEqual(state.lastEscalationSuccessAt, t0)
        XCTAssertNil(state.lastEscalationError)
        // the readings' state is not touched: no bubble to edit, no "last sent"
        XCTAssertTrue(state.bubbles.isEmpty)
        XCTAssertNil(state.lastSuccessAt)
        XCTAssertNil(state.lastAttemptAt)
    }

    func testAWebhookEscalationFailureIsRecordedWithoutTheSecrets() async {
        let transport = FakeOutboundTransport()
        let store = OutboundApiStore(defaults: defaults, secretStore: OutboundApiMemorySecretStore())
        let dispatcher = OutboundApiDispatcher(store: store, transport: transport)
        let destination = OutboundApiDestination(name: "Hook", preset: .customJSON)
        transport.responses = [(500, "bad https://example.com/hook?key=SECRET99")]
        let result = await dispatcher.deliverEscalation(destination: destination, secrets: OutboundApiSecrets(url: "https://example.com/hook?key=SECRET99", headers: "X-Test: 1"),
                                                        escalation: escalation(), now: t0)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(transport.json(at: 0)["schema"] as? String, "xdrip.outbound.escalation.v1")
        let state = store.state(id: destination.id)
        XCTAssertEqual(state.lastEscalationError, "bad ***")
        XCTAssertEqual(state.lastEscalationAt, t0)
        XCTAssertNil(state.lastEscalationSuccessAt)
    }

    // MARK: Manager

    private struct Rig {
        let manager: AlarmEscalationManager
        let escalationStore: AlarmEscalationStore
        let outboundStore: OutboundApiStore
        let transport: FakeOutboundTransport
        let telegram: OutboundApiDestination
        let webhook: OutboundApiDestination
    }

    private func makeRig(withDestinations: Bool = true) -> Rig {
        let transport = FakeOutboundTransport()
        let outboundStore = OutboundApiStore(defaults: defaults, secretStore: OutboundApiMemorySecretStore())
        let escalationStore = AlarmEscalationStore(defaults: defaults)
        escalationStore.updateSettings {
            $0 = AlarmEscalationSettings()
            $0.enabled = true
            $0.userName = "Anna"
        }
        var telegram = OutboundApiDestination(name: "Family", preset: .telegramBot, chatId: "42")
        telegram.enabled = false
        telegram.receivesEscalations = true
        var webhook = OutboundApiDestination(name: "Hook", preset: .customJSON)
        webhook.receivesEscalations = true
        if withDestinations {
            outboundStore.upsert(telegram, secrets: OutboundApiSecrets(token: token))
            outboundStore.upsert(webhook, secrets: OutboundApiSecrets(url: "https://example.com/hook"))
        }
        let current = reading()
        let manager = AlarmEscalationManager(escalationStore: escalationStore, outboundStore: outboundStore,
                                             dispatcher: OutboundApiDispatcher(store: outboundStore, transport: transport),
                                             locator: FakeEscalationLocator(), readingProvider: { _ in current })
        return Rig(manager: manager, escalationStore: escalationStore, outboundStore: outboundStore, transport: transport,
                   telegram: telegram, webhook: webhook)
    }

    func testAnEscalationGoesToEveryDestinationThatGetsIt() async {
        let rig = makeRig()
        let outcome = await rig.manager.send(reason: .lowNotAcknowledged, startedAt: at(-3600), test: false, now: t0)
        XCTAssertEqual(outcome, .sent(delivered: 2, total: 2))
        XCTAssertEqual(rig.transport.requests.count, 2)
        let text = rig.transport.json(at: 0)["text"] as? String ?? ""
        XCTAssertTrue(text.contains("Anna"), text)
        XCTAssertTrue(text.contains("54 mg/dL"), text)
        let body = rig.transport.json(at: 1)
        XCTAssertEqual(body["reason"] as? String, "did_not_acknowledge_low_alert")
        XCTAssertEqual(body["unacknowledged_seconds"] as? Int, 3600)
        XCTAssertEqual(body["event_id"] as? String, "escalation:did_not_acknowledge_low_alert:1799996400000")
        XCTAssertEqual(body["test"] as? Bool, false)
        XCTAssertEqual(body["glucose_mgdl"] as? Int, 54)
        XCTAssertNil(body["latitude"])
    }

    func testATestMessageSaysItIsATestAndStartsNoLimit() async {
        let rig = makeRig()
        let outcome = await rig.manager.sendTest(now: t0)
        XCTAssertEqual(outcome, .sent(delivered: 2, total: 2))
        let body = rig.transport.json(at: 1)
        XCTAssertEqual(body["test"] as? Bool, true)
        XCTAssertEqual(body["reason"] as? String, "testing_feature")
        XCTAssertTrue((body["event_id"] as? String ?? "").hasPrefix("test-"))
        let state = rig.escalationStore.state
        XCTAssertEqual(state.lastOutcome?.reason, .testing)
        XCTAssertEqual(state.lastOutcome?.delivered, 2)
        XCTAssertTrue(state.lastSentAt.isEmpty)
    }

    func testAskingForHelpIsNotATest() async {
        let rig = makeRig()
        _ = await rig.manager.requestAssistance(now: t0)
        let body = rig.transport.json(at: 1)
        XCTAssertEqual(body["test"] as? Bool, false)
        XCTAssertEqual(body["reason"] as? String, "requested_assistance")
        XCTAssertTrue((body["event_id"] as? String ?? "").hasPrefix("help-"))
    }

    func testWithoutADestinationNothingIsSentOrMarked() async {
        let rig = makeRig(withDestinations: false)
        let outcome = await rig.manager.sendTest(now: t0)
        XCTAssertEqual(outcome, .noDestination)
        XCTAssertTrue(rig.transport.requests.isEmpty)
        XCTAssertNil(rig.escalationStore.state.lastOutcome)
        // an alarm that is due, with nowhere to send it, does not even count as an attempt
        rig.escalationStore.updateSettings { $0.lowEnabled = true }
        rig.escalationStore.noteRaised(kind: .low, at: at(-3601))
        rig.manager.evaluate(now: t0)
        XCTAssertTrue(rig.escalationStore.state.lastAttemptAt.isEmpty)
    }

    func testAFailedSendIsRecordedWithItsError() async {
        let rig = makeRig()
        rig.transport.failure = URLError(.notConnectedToInternet)
        let outcome = await rig.manager.sendTest(now: t0)
        guard case .failed(let message) = outcome else { return XCTFail("expected a failure, got \(outcome)") }
        XCTAssertFalse(message.isEmpty)
        let state = rig.escalationStore.state
        XCTAssertEqual(state.lastOutcome?.delivered, 0)
        XCTAssertEqual(state.lastOutcome?.total, 2)
        XCTAssertFalse((state.lastOutcome?.error ?? "").isEmpty)
    }

    func testEvaluateSendsOnceForAnAlarmThatIsDue() async {
        let rig = makeRig()
        rig.escalationStore.updateSettings { $0.lowEnabled = true }
        rig.escalationStore.noteRaised(kind: .low, at: at(-3600))
        rig.manager.evaluate(now: t0)
        // the attempt is marked at once, the send finishes a moment later
        XCTAssertEqual(rig.escalationStore.state.lastAttemptAt["low"], t0)
        for _ in 0..<100 where rig.escalationStore.state.lastSentAt["low"] == nil {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(rig.escalationStore.state.lastSentAt["low"])
        XCTAssertEqual(rig.transport.requests.count, 2)
        XCTAssertEqual(rig.escalationStore.state.lastOutcome?.reason, .lowNotAcknowledged)
        // the same alarm does not send again within three hours
        rig.manager.evaluate(now: at(60))
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(rig.transport.requests.count, 2)
    }
}

/// The placeholders a message can add to the reading (docs/outbound-api.md). The expected values come
/// from `tools/outbound_tokens_reference.py`.
final class OutboundApiExtraTokenTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func dose(_ secondsAgo: TimeInterval, _ units: Double, _ notes: String? = nil,
                      _ kind: ExperimentalTreatment.Kind = .bolus) -> ExperimentalTreatment {
        ExperimentalTreatment(date: now.addingTimeInterval(-secondsAgo), amount: units, kind: kind, notes: notes)
    }

    func testInsulinPlaceholderNamesAreThoseOfJugglucoNGPresets() {
        XCTAssertEqual(InsulinProfile.allCases.map { OutboundApiInsulinTokens.slug(of: $0) }, [
            "rapid_acting_generic", "long_acting_generic", "humulin_r_novolin_r", "novorapid_novolog", "humalog", "apidra",
            "fiasp", "lyumjev", "afrezza", "humulin_n_novolin_n", "ultra_long_basal_generic", "lantus_basaglar_semglee",
            "toujeo", "levemir", "tresiba", "awiqli", "humulin_r_u_500", "ryzodeg", "novolog_mix_70_30_novomix_30",
            "humalog_mix_50_50", "humalog_mix_75_25", "humulin_70_30_novolin_70_30"
        ])
        XCTAssertEqual(OutboundApiInsulinTokens.slug(for: "  Fast  Insulin "), "fast_insulin")
        XCTAssertEqual(OutboundApiInsulinTokens.slug(for: "Інсулін 2"), "інсулін_2")
        XCTAssertEqual(OutboundApiInsulinTokens.slug(for: "---"), "")
    }

    func testUnitsKeepAtMostTwoDecimals() {
        let values: [Double] = [12, 0.5, 10, 2.25, 3.456, 0.004, 0.0004]
        XCTAssertEqual(values.map { OutboundApiInsulinTokens.formatUnits($0) }, ["12", "0.5", "10", "2.25", "3.46", "0", "0"])
    }

    func testInsulinFiguresFromTheLoggedDoses() {
        let doses = [
            dose(9 * 3600, 1),
            dose(30_000, 0.5, "Fiasp"),
            dose(3 * 3600, 4),
            dose(2 * 3600, 14, "Tresiba", .basalInjection),
            dose(1800, 2.5, "NovoRapid"),
            dose(0, 0, "Tresiba", .basalInjection),
            dose(-600, 3),
            dose(600, 30, nil, .carbs)
        ]
        let insulins = OutboundApiInsulinTokens.insulins(doses: doses, onBoard: [.aspart: 3.456, .degludec: 12, .fiasp: 0.0004],
                                                         bolusDefault: .aspart, basalDefault: .glargineU100, now: now, calendar: utc)
        let values = OutboundApiInsulinTokens.values(insulins, formatTime: { String(Int($0.timeIntervalSince1970)) })

        XCTAssertEqual(insulins.count, InsulinProfile.allCases.count)
        XCTAssertEqual(values["novorapid_novolog"], "2.5")
        XCTAssertEqual(values["novorapid_novolog_time"], "1799998200")
        XCTAssertEqual(values["novorapid_novolog_ago"], "30")
        XCTAssertEqual(values["novorapid_novolog_iob"], "3.46")
        XCTAssertEqual(values["novorapid_novolog_today"], "6.5")
        XCTAssertEqual(values["tresiba"], "14")
        XCTAssertEqual(values["tresiba_time"], "1799992800")
        XCTAssertEqual(values["tresiba_ago"], "120")
        XCTAssertEqual(values["tresiba_iob"], "12")
        XCTAssertEqual(values["tresiba_today"], "14")
        XCTAssertEqual(values["fiasp"], "0.5")
        XCTAssertEqual(values["fiasp_time"], "1799970000")
        XCTAssertEqual(values["fiasp_ago"], "500")
        XCTAssertEqual(values["fiasp_iob"], "0")
        XCTAssertEqual(values["fiasp_today"], "0")
        XCTAssertEqual(values["humalog"], "")
        XCTAssertEqual(values["humalog_time"], "")
        XCTAssertEqual(values["humalog_ago"], "")
        XCTAssertEqual(values["humalog_iob"], "0")
        XCTAssertEqual(values["humalog_today"], "0")
    }

    func testRawTemperatureBatteryAndTherapyPlaceholders() {
        var reading = OutboundApiReading(eventId: "e", sensorId: "S1", timestamp: now, mgdl: 123.4, slopeMgdlPerMinute: nil,
                                         trendName: "", isMmol: false, test: false)
        reading.rawMgdl = 131.2
        reading.extras = OutboundApiExtras(iob: 1.234, cob: 12.34, temperatureC: 33.44, battery: .percentage(percentage: 87))

        func values(_ reading: OutboundApiReading) -> [String: String] {
            OutboundApiTemplate.values(reading: reading, recipient: "", lowMgdl: 70, highMgdl: 180,
                                       formatTime: { _ in "T" }, formatClock: { _ in "C" })
        }
        let all = values(reading)
        XCTAssertEqual(all["raw"], "131")
        XCTAssertEqual(all["raw_mgdl"], "131")
        XCTAssertEqual(all["raw_mmol"], "7.28")
        XCTAssertEqual(all["temp"], "33.4")
        XCTAssertEqual(all["battery"], "87%")
        XCTAssertEqual(all["iob"], "1.23")
        XCTAssertEqual(all["cob"], "12.3")
        XCTAssertEqual(all["journal_iob"], "1.23")
        XCTAssertEqual(all["journal_cob"], "12.3")

        reading.isMmol = true
        reading.extras = OutboundApiExtras(iob: 0, cob: 0,
                                           battery: .dexcom(family: .g5, voltageA: 316, voltageB: 300, resist: 1, runtime: 1, temperature: 1))
        let zero = values(reading)
        XCTAssertEqual(zero["raw"], "7.3")
        XCTAssertEqual(zero["temp"], "")
        XCTAssertEqual(zero["battery"], "3.160 V")
        XCTAssertEqual(zero["iob"], "0.00")
        XCTAssertEqual(zero["cob"], "0.0")

        reading.rawMgdl = nil
        reading.extras = OutboundApiExtras()
        let none = values(reading)
        for name in ["raw", "raw_mgdl", "raw_mmol", "temp", "battery", "iob", "cob"] {
            XCTAssertEqual(none[name], "", name)
        }
    }

    func testTherapyAmountsAreUnknownRatherThanZeroWithoutData() {
        let empty = TherapyMetricState(source: .local, referenceDate: now, reason: .noTreatments)
        XCTAssertEqual(OutboundApiTemplate.amount(of: empty, at: now, emptyIsZero: true), 0)
        XCTAssertNil(OutboundApiTemplate.amount(of: empty, at: now, emptyIsZero: false))

        let current = TherapyMetricState(amount: 1.5, source: .local, referenceDate: now, expiresAt: now.addingTimeInterval(600),
                                         visibilityDeadline: now.addingTimeInterval(3600))
        XCTAssertEqual(OutboundApiTemplate.amount(of: current, at: now, emptyIsZero: true), 1.5)

        let stale = TherapyMetricState(amount: 1.5, source: .nightscout, referenceDate: now.addingTimeInterval(-3600), reason: .stale)
        XCTAssertNil(OutboundApiTemplate.amount(of: stale, at: now, emptyIsZero: true))
    }

    func testPlaceholderNamesAreReadAsRenderReadsThem() {
        XCTAssertEqual(OutboundApiTemplate.placeholderNames(in: "{value} {fiasp_iob} {{x}} {bad name} {} {\"a\": {iob}}"),
                       ["value", "fiasp_iob", "x", "iob"])
        XCTAssertTrue(OutboundApiInsulinTokens.placeholderNames.contains("fiasp_iob"))
        XCTAssertTrue(OutboundApiInsulinTokens.placeholderNames.isDisjoint(with: Set(OutboundApiTemplate.tokenNames)))
    }
}

/// The example course and the destination lines of the escalation screen.
final class AlarmEscalationScreenTests: XCTestCase {
    func testTheExampleUsesTheFirstAlarmThatIsOn() {
        var settings = AlarmEscalationSettings()
        settings.lowestMinutes = 15
        settings.lowMinutes = 30
        settings.highMinutes = 240
        XCTAssertEqual(AlarmEscalationExample(settings: settings)?.reason, .lowestNotAcknowledged)
        XCTAssertEqual(AlarmEscalationExample(settings: settings)?.messageMinute, 3 * 60 + 27)
        settings.lowestEnabled = false
        XCTAssertEqual(AlarmEscalationExample(settings: settings)?.reason, .lowNotAcknowledged)
        settings.lowEnabled = false
        settings.highEnabled = true
        XCTAssertEqual(AlarmEscalationExample(settings: settings)?.messageMinute, 7 * 60 + 12)
        settings.highEnabled = false
        XCTAssertNil(AlarmEscalationExample(settings: settings))
    }

    func testTheLastMessageOfADestinationIsReachedFailedOrMissing() {
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        var state = OutboundApiDestinationState()
        XCTAssertEqual(AlarmEscalationCheck(state), .never)
        state.lastEscalationAt = first
        state.lastEscalationSuccessAt = first
        XCTAssertEqual(AlarmEscalationCheck(state), .reached(first))
        state.lastEscalationAt = first.addingTimeInterval(60)
        state.lastEscalationError = "404"
        XCTAssertEqual(AlarmEscalationCheck(state), .failed(first.addingTimeInterval(60), "404"))
    }
}
