import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import xdrip

// The record numbers and history selections come from tools/libreview_reference/run.py, which runs Glucy's
// (Juggluco's) unchanged C++ on the same generated streams.

private let activation = Date(timeIntervalSince1970: 1_796_000_000)

/// Libre 2 reading of sensor minute `minute`, stored 7 s after the minute, as in the reference.
private func libre2Reading(_ minute: Int) -> LibreViewReading {
    LibreViewReading(date: activation.addingTimeInterval(Double(minute * 60 + 7)),
                     mgDl: Double(90 + (minute * 7) % 41), trend: nil)
}

private func libre2Readings(_ minutes: [ClosedRange<Int>], without: Set<Int> = []) -> [LibreViewReading] {
    minutes.flatMap { $0 }.filter { !without.contains($0) }.map(libre2Reading)
}

private func libre3Reading(_ lifeCount: Int) -> LibreViewReading {
    LibreViewReading(date: activation.addingTimeInterval(Double(lifeCount * 60)),
                     mgDl: Double(100 + (lifeCount * 3) % 53), trend: nil)
}

private func libre3Readings(_ lifeCounts: [ClosedRange<Int>], without: Set<Int> = []) -> [LibreViewReading] {
    lifeCounts.flatMap { $0 }.filter { !without.contains($0) }.map(libre3Reading)
}

private let libre2Base = LibreViewRecordNumber.base(serial: "0M00009DHCR", family: .libre2)
private let libre3Base = LibreViewRecordNumber.base(serial: "0H2TVZ0KQ", family: .libre3)

/// "bucket,seconds after activation,value" for each entry
private func describe(_ history: LibreViewHistory, base: Int64) -> [String] {
    history.entries.map { entry in
        "\(entry.recordNumber ^ base),\(Int(entry.date.timeIntervalSince(activation).rounded(.down))),\(Int(entry.mgDl))"
    }
}

final class LibreViewRecordNumberTests: XCTestCase {
    func testLibre2SerialNumbers() {
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "0M00009DHCR", family: .libre2), -6917528866305212416)
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "0MBIOS12345", family: .libre2), -6772848122526613504)
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "3MH00ZZ99AC", family: .libre2), -6629281071494938624)
    }

    func testLibre3SerialNumbersUseTheLastNineCharacters() {
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "0H2TVZ0KQ", family: .libre3), 289811457006632960)
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "0D1234ABC", family: .libre3), 216772639934906368)
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "ZZZZZZZZZ", family: .libre3), -524288)
        XCTAssertEqual(LibreViewRecordNumber.base(serial: "XY0H2TVZ0KQ", family: .libre3), 289811457006632960)
    }
}

final class LibreViewFormatTests: XCTestCase {
    func testTrendNamesFollowTheLibreArrows() {
        XCTAssertEqual(LibreViewTrend.name(perMinute: nil), "Undetermined")
        XCTAssertEqual(LibreViewTrend.name(perMinute: -2.1), "FallingQuickly")
        XCTAssertEqual(LibreViewTrend.name(perMinute: -1.5), "Falling")
        XCTAssertEqual(LibreViewTrend.name(perMinute: -1), "Stable")
        XCTAssertEqual(LibreViewTrend.name(perMinute: 0), "Stable")
        XCTAssertEqual(LibreViewTrend.name(perMinute: 1), "Stable")
        XCTAssertEqual(LibreViewTrend.name(perMinute: 2), "Rising")
        XCTAssertEqual(LibreViewTrend.name(perMinute: 2.5), "RisingQuickly")
        XCTAssertEqual(LibreViewTrend.name(perMinute: .nan), "Undetermined")
    }

    func testTimestamps() {
        // 1_796_000_000 is 2026-11-30T00:53:20Z
        let date = Date(timeIntervalSince1970: 1_796_000_000.125)
        XCTAssertEqual(LibreViewTimestamp.utc(date), "2026-11-30T00:53:20.125Z")
        XCTAssertEqual(LibreViewTimestamp.local(date, timeZone: TimeZone(secondsFromGMT: 7200)!),
                       "2026-11-30T02:53:20.125+02:00")
        XCTAssertEqual(LibreViewTimestamp.local(date, timeZone: TimeZone(secondsFromGMT: -12600)!),
                       "2026-11-29T21:23:20.125-03:30")
        XCTAssertEqual(LibreViewTimestamp.local(date, timeZone: TimeZone(secondsFromGMT: 0)!),
                       "2026-11-30T00:53:20.125+00:00")
    }
}

final class LibreViewLibre2HistoryTests: XCTestCase {
    private func plan(_ readings: [LibreViewReading], cursor: Int? = nil) -> LibreViewHistory {
        LibreViewHistoryPlanner.libre2(readings: readings, activation: activation, cursor: cursor, base: libre2Base)
    }

    func testFirstUploadSendsWholeQuarterHours() {
        let history = plan(libre2Readings([1...60]))
        XCTAssertEqual(describe(history, base: libre2Base), ["15,907,110", "30,1807,111", "45,2707,110"])
        XCTAssertEqual(history.cursor, 53)
    }

    func testTheNextUploadContinuesAfterTheLastSentMinute() {
        let history = plan(libre2Readings([1...100]), cursor: 53)
        XCTAssertEqual(describe(history, base: libre2Base), ["60,3607,108", "75,4507,112", "90,5407,108"])
        XCTAssertEqual(history.cursor, 98)
    }

    func testAQuarterHourWithoutItsLastMinutesWaits() {
        let holes = plan(libre2Readings([5...50], without: Set(20...31).union([37])))
        XCTAssertEqual(describe(holes, base: libre2Base), ["15,817,109"])
        XCTAssertEqual(holes.cursor, 20)

        let held = plan(libre2Readings([1...30], without: [22]))
        XCTAssertEqual(held.entries, [])
        XCTAssertEqual(held.cursor, 8)

        let resumed = plan(libre2Readings([1...40], without: [22]))
        XCTAssertEqual(describe(resumed, base: libre2Base), ["15,877,110", "30,1807,111"])
        XCTAssertEqual(resumed.cursor, 38)
    }

    func testAStartInTheMiddleOfTheSensor() {
        let history = plan(libre2Readings([500...560], without: [510, 511]))
        XCTAssertEqual(describe(history, base: libre2Base), ["510,30602,111", "525,31507,113", "540,32407,106"])
        XCTAssertEqual(history.cursor, 548)
    }

    func testBoundaries() {
        let exact = plan(libre2Readings([1...37]))
        XCTAssertEqual(describe(exact, base: libre2Base), ["15,907,110", "30,1807,111"])
        XCTAssertEqual(exact.cursor, 38)

        let short = plan(libre2Readings([1...21]))
        XCTAssertEqual(short.entries, [])
        XCTAssertEqual(short.cursor, 8)

        let one = plan(libre2Readings([8...22]))
        XCTAssertEqual(describe(one, base: libre2Base), ["15,907,110"])
        XCTAssertEqual(one.cursor, 23)
    }

    func testAfterAGap() {
        let history = plan(libre2Readings([1...37, 100...130]), cursor: 38)
        XCTAssertEqual(describe(history, base: libre2Base), ["105,6367,110", "120,7207,110"])
        XCTAssertEqual(history.cursor, 128)
    }

    func testNothingToSendKeepsTheCursor() {
        let history = plan(libre2Readings([1...60]), cursor: 61)
        XCTAssertEqual(history, LibreViewHistory(entries: [], cursor: 61))
        XCTAssertEqual(plan([], cursor: 40), LibreViewHistory(entries: [], cursor: 40))
    }
}

final class LibreViewLibre3HistoryTests: XCTestCase {
    private func plan(_ readings: [LibreViewReading], cursor: Int? = nil) -> LibreViewHistory {
        LibreViewHistoryPlanner.libre3(readings: readings, activation: activation, cursor: cursor, base: libre3Base)
    }

    /// "lifeCount,value" for each entry
    private func describeSlots(_ history: LibreViewHistory) -> [String] {
        history.entries.map { "\($0.recordNumber ^ libre3Base),\(Int($0.mgDl))" }
    }

    private func slots(_ lifeCounts: ClosedRange<Int>, without: Set<Int> = []) -> [String] {
        lifeCounts.filter { $0 % 5 == 0 && !without.contains($0) }.map { "\($0),\(Int(libre3Reading($0).mgDl))" }
    }

    func testEveryFiveMinuteSlotIsSent() {
        let history = plan(libre3Readings([60...182]))
        XCTAssertEqual(describeSlots(history), slots(60...180))
        XCTAssertEqual(describeSlots(history).first, "60,121")
        XCTAssertEqual(describeSlots(history).last, "180,110")
        XCTAssertEqual(history.cursor, 37)
        XCTAssertEqual(history.entries.first?.date, activation.addingTimeInterval(3600))
    }

    func testARecentHoleHoldsTheCursorUntilItIsHalfAnHourOld() {
        let recent = plan(libre3Readings([60...110], without: [100]))
        XCTAssertEqual(describeSlots(recent), slots(60...95))
        XCTAssertEqual(recent.cursor, 20)

        let old = plan(libre3Readings([60...140], without: [100]))
        XCTAssertEqual(describeSlots(old), slots(60...140, without: [100]))
        XCTAssertEqual(old.cursor, 29)

        let boundary = plan(libre3Readings([60...130], without: [100]))
        XCTAssertEqual(describeSlots(boundary), slots(60...130, without: [100]))
        XCTAssertEqual(boundary.cursor, 27)
    }

    func testContinuingFromTheCursor() {
        let history = plan(libre3Readings([140...201]), cursor: 28)
        XCTAssertEqual(describeSlots(history), slots(140...200))
        XCTAssertEqual(history.cursor, 41)

        let none = plan(libre3Readings([140...201]), cursor: 41)
        XCTAssertEqual(none, LibreViewHistory(entries: [], cursor: 41))
        XCTAssertEqual(plan([], cursor: 12), LibreViewHistory(entries: [], cursor: 12))
    }

    func testAFirstUploadStartsAtTheFirstReadingNotAtActivation() {
        // only the newest readings: the slots before them were never stored and must not hold the cursor
        let history = plan(libre3Readings([201...212]))
        XCTAssertEqual(describeSlots(history), ["205,132", "210,147"])
        XCTAssertEqual(history.cursor, 43)
    }
}

// MARK: - Fakes

/// Answers like LibreView; `queued` replies for "METHOD path" are used first, then the defaults.
private final class FakeLibreView: LibreViewTransport {
    var requests: [URLRequest] = []
    var queued: [String: [(Int, String)]] = [:]
    var offline = false
    var onRequest: ((URLRequest) -> Void)?

    static let defaults: [String: String] = [
        "GET /Payloads/Mobile/FSLibre3/Android/Assets/3.3.0/DE.json":
            #"{"Configuration":"https://fsll3.freestyleserver.com/libre3-config.json","TermsOfUseVersion":"x"}"#,
        "GET /libre3-config.json": #"{"newYuUrl":"https://api-eu.libreview.io/","newYuApiKey":"key3"}"#,
        "GET /Payloads/Mobile/FSLibreLink/Android/Config/FSLibreLink_Android_2.10_GB_config.json":
            #"{"newYuUrl":"https://api.libreview.io","newYuApiKey":"key2"}"#,
        "POST /api/nisperson/getauthentication":
            #"{"status":0,"result":{"UserToken":"token1","AccountId":"account","DateOfBirth":"631152000","FirstName":"Ann","LastName":"Bee","GuardianFirstName":"","GuardianLastName":""}}"#,
        "POST /api/nisperson/getAccountInfo": #"{"status":0,"result":{}}"#,
        "PUT /api/nisperson": #"{"status":0}"#,
        "POST /api/measurements": #"{"status":0,"result":{}}"#,
    ]

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        onRequest?(request)
        // like URLSession, a cancelled task's request fails
        try Task.checkCancellation()
        if offline { throw URLError(.notConnectedToInternet) }
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path)"
        if var replies = queued[key], !replies.isEmpty {
            let reply = replies.removeFirst()
            queued[key] = replies
            return (Data(reply.1.utf8), reply.0)
        }
        guard let body = Self.defaults[key] else { return (Data(), 404) }
        return (Data(body.utf8), 200)
    }

    var summary: [String] {
        requests.map { "\($0.httpMethod ?? "GET") \($0.url!.path)" }
    }

    func body(_ index: Int) -> [String: Any] {
        guard let data = requests[index].httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    func lastBody(_ path: String) -> [String: Any] {
        guard let index = requests.lastIndex(where: { $0.url!.path == path }) else { return [:] }
        return body(index)
    }
}

private final class MemorySecrets: LibreViewSecretStoring {
    var value: LibreViewSecrets?
    init(_ value: LibreViewSecrets?) { self.value = value }
    func load() -> LibreViewSecrets? { value }
    func save(_ secrets: LibreViewSecrets) throws { value = secrets }
    func delete() { value = nil }
}

private final class MemoryState: LibreViewStateStoring {
    var value = LibreViewState()
    func load() -> LibreViewState { value }
    func save(_ state: LibreViewState) { value = state }
}

private func measurementLog(_ body: [String: Any]) -> [String: Any] {
    (body["DeviceData"] as? [String: Any])?["measurementLog"] as? [String: Any] ?? [:]
}

private func entries(_ body: [String: Any], _ name: String) -> [[String: Any]] {
    measurementLog(body)[name] as? [[String: Any]] ?? []
}

// MARK: - Engine

@MainActor
final class LibreViewEngineTests: XCTestCase {
    private var server = FakeLibreView()
    private var secrets = MemorySecrets(LibreViewSecrets(email: "Person@Example.com", password: "secret"))
    private var state = MemoryState()
    private var now = activation.addingTimeInterval(200 * 60)
    private var ids = 0

    private let phone = LibreViewPhone(usesMgDl: false, lowMgDl: 72, highMgDl: 180, uses24HourClock: true, language: "uk",
                                       culture: "uk-UA", model: "iPhone16,1", timeZone: TimeZone(secondsFromGMT: 7200)!,
                                       country: .gb)
    private let libre3 = LibreViewSensor(family: .libre3, serial: "0H2TVZ0KQ", activation: activation)
    private let libre2 = LibreViewSensor(family: .libre2, serial: "0M00009DHCR", activation: activation)

    private lazy var engine = LibreViewEngine(
        transport: server, secrets: secrets, state: state,
        now: { [unowned self] in MainActor.assumeIsolated { self.now } },
        newDeviceID: { [unowned self] in MainActor.assumeIsolated { self.ids += 1; return "device-\(self.ids)" } })

    private func enable(at minute: Int) {
        state.value.enable(at: activation.addingTimeInterval(Double(minute) * 60))
    }

    /// readings every minute from `first` up to the sensor minute of `now`
    private func readings(from first: Int, trend: Double? = 0.5) -> (Date) -> [LibreViewReading] {
        let newest = Int(now.timeIntervalSince(activation) / 60)
        let all = (first...newest).map { minute in
            LibreViewReading(date: activation.addingTimeInterval(Double(minute * 60)),
                             mgDl: Double(100 + (minute * 3) % 53), trend: trend)
        }
        return { since in all.filter { $0.date >= since } }
    }

    private func sync(_ sensor: LibreViewSensor, first: Int = 60) async -> LibreViewOutcome {
        await engine.sync(sensor: sensor, phone: phone, readings: readings(from: first))
    }

    func testOffByDefaultSendsNothing() async {
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .off)
        XCTAssertEqual(server.summary, [])
    }

    func testWithoutASignInNothingIsSent() async {
        secrets.value = nil
        enable(at: 150)
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .notSignedIn)
        secrets.value = LibreViewSecrets(email: "", password: "x")
        let again = await sync(libre3)
        XCTAssertEqual(again, .notSignedIn)
        XCTAssertEqual(server.summary, [])
    }

    func testTheFirstLibre3UploadSignsInRegistersTheSensorAndSendsHistory() async throws {
        enable(at: 150)
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .uploaded(current: true, history: 11))
        XCTAssertEqual(server.summary, [
            "GET /Payloads/Mobile/FSLibre3/Android/Assets/3.3.0/DE.json",
            "GET /libre3-config.json",
            "POST /api/nisperson/getauthentication",
            "PUT /api/nisperson",
            "POST /api/measurements",
        ])

        let auth = server.requests[2]
        XCTAssertEqual(auth.url?.absoluteString, "https://api-eu.libreview.io/api/nisperson/getauthentication")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "Platform"), "Android")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "Version"), "3.3.0")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "Abbott-ADC-App-Platform"), "Android/14/FSL3/3.3.0.9092")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "Accept-Language"), "uk-UA")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "x-api-key"), "key3")
        XCTAssertEqual(auth.value(forHTTPHeaderField: "x-newyu-token"), "")
        let authBody = server.body(2)
        XCTAssertEqual(authBody["Culture"] as? String, "uk-UA")
        XCTAssertEqual(authBody["DeviceId"] as? String, "device-1")
        XCTAssertEqual(authBody["UserName"] as? String, "Person@Example.com")
        XCTAssertEqual(authBody["Password"] as? String, "secret")
        XCTAssertEqual(authBody["SetDevice"] as? Bool, false)
        XCTAssertEqual(authBody["Domain"] as? String, "Libreview")
        XCTAssertEqual(authBody["GatewayType"] as? String, "FSLibreLink3.Android")

        let registration = server.body(3)
        XCTAssertEqual(registration["DomainData"] as? String, "{\n \"activeSensor\" : \"0H2TVZ0KQ\"\n}")
        XCTAssertEqual(registration["UserToken"] as? String, "token1")
        XCTAssertEqual(registration["DateOfBirth"] as? Int, 631152000)
        XCTAssertEqual(registration["FirstName"] as? String, "Ann")
        XCTAssertEqual(registration["GatewayType"] as? String, "FSLibreLink3.Android")

        let upload = server.requests[4]
        XCTAssertEqual(upload.value(forHTTPHeaderField: "x-newyu-token"), "token1")
        XCTAssertEqual(upload.value(forHTTPHeaderField: "x-api-key"), "key3")
        let body = server.body(4)
        XCTAssertEqual(body["UserToken"] as? String, "token1")
        XCTAssertEqual(body["GatewayType"] as? String, "FSLibreLink3.Android")
        let settings = (body["DeviceData"] as? [String: Any])?["deviceSettings"] as? [String: Any]
        XCTAssertEqual((settings?["factoryConfig"] as? [String: Any])?["UOM"] as? String, "mmol/L")
        XCTAssertEqual(settings?["timestamp"] as? String, "2026-11-30T06:13:20.000+02:00")
        let misc = settings?["miscellaneous"] as? [String: Any]
        XCTAssertEqual(misc?["selectedLanguage"] as? String, "uk")
        XCTAssertEqual(misc?["valueGlucoseTargetRangeLowInMgPerDl"] as? Int, 72)
        XCTAssertEqual(misc?["valueGlucoseTargetRangeHighInMgPerDl"] as? Int, 180)
        XCTAssertEqual(misc?["selectedTimeFormat"] as? String, "24hr")

        let current = entries(body, "currentGlucoseEntries")
        XCTAssertEqual(current.count, 1)
        XCTAssertEqual((current.first?["recordNumber"] as? NSNumber)?.int64Value, 289811457006632960 | 200)
        XCTAssertEqual((current.first?["valueInMgPerDl"] as? NSNumber)?.doubleValue, Double(100 + 600 % 53))
        XCTAssertEqual((current.first?["extendedProperties"] as? [String: Any])?["trendArrow"] as? String, "Stable")
        XCTAssertEqual((current.first?["extendedProperties"] as? [String: Any])?["factoryTimestamp"] as? String,
                       "2026-11-30T04:13:20.000Z")

        let history = entries(body, "scheduledContinuousGlucoseEntries")
        XCTAssertEqual(history.map { ($0["recordNumber"] as? NSNumber)?.int64Value },
                       stride(from: 150, through: 200, by: 5).map { Int64(289811457006632960) | Int64($0) })
        XCTAssertEqual((history.first?["extendedProperties"] as? [String: Any])?["canMerge"] as? Bool, true)

        let start = entries(body, "genericEntries")
        XCTAssertEqual(start.count, 1)
        XCTAssertEqual(start.first?["type"] as? String, "com.abbottdiabetescare.informatics.sensorstart")
        XCTAssertEqual((start.first?["extendedProperties"] as? [String: Any])?["wearDuration"] as? Int, 21600)
        XCTAssertEqual((start.first?["extendedProperties"] as? [String: Any])?["factoryTimestamp"] as? String,
                       "2026-11-30T00:53:20.000Z")

        let sensorState = try XCTUnwrap(state.value.sensors["0H2TVZ0KQ"])
        XCTAssertTrue(sensorState.registered)
        XCTAssertTrue(sensorState.sensorStartSent)
        XCTAssertEqual(sensorState.cursor, 41)
        XCTAssertEqual(sensorState.lastCurrentMinute, 200)
        XCTAssertEqual(state.value.lastSuccess, now)
        XCTAssertNil(state.value.lastError)
        XCTAssertEqual(secrets.value?.sessions["libre3"]?.token, "token1")
        XCTAssertEqual(secrets.value?.sessions["libre3"]?.configuration?.baseURL, "https://api-eu.libreview.io")
    }

    func testAnUploadCutShortByIOSIsNotCountedAsAFailure() async {
        enable(at: 150)
        let task = Task { @MainActor in await self.sync(self.libre3) }
        server.onRequest = { request in
            if request.url!.path == "/api/measurements" { task.cancel() }
        }
        _ = await task.value
        XCTAssertEqual(state.value.failures, 0)
        XCTAssertNil(state.value.nextAttempt)
        XCTAssertNil(state.value.lastError)
    }

    func testTheSensorStartStaysAsFirstSeen() async {
        enable(at: 150)
        _ = await sync(libre2)
        now = now.addingTimeInterval(60)
        server.requests = []
        // the sensor's age comes in whole minutes, so its start comes out a little different every time
        let drifted = LibreViewSensor(family: .libre2, serial: "0M00009DHCR", activation: activation.addingTimeInterval(50))
        let outcome = await sync(drifted)
        XCTAssertEqual(outcome, .uploaded(current: true, history: 0))
        let current = entries(server.body(0), "currentGlucoseEntries")
        XCTAssertEqual((current.first?["recordNumber"] as? NSNumber)?.intValue, 201 * 256)
    }

    func testTheNextMinuteSendsOnlyTheNewValue() async {
        enable(at: 150)
        _ = await sync(libre3)
        server.requests = []

        now = now.addingTimeInterval(10)
        let soon = await sync(libre3)
        XCTAssertEqual(soon, .waiting)

        now = now.addingTimeInterval(50)
        let next = await sync(libre3)
        XCTAssertEqual(next, .uploaded(current: true, history: 0))
        XCTAssertEqual(server.summary, ["POST /api/measurements"])
        let body = server.body(0)
        XCTAssertEqual(entries(body, "currentGlucoseEntries").count, 1)
        XCTAssertEqual(entries(body, "scheduledContinuousGlucoseEntries").count, 0)
        XCTAssertEqual(entries(body, "genericEntries").count, 0)

        server.requests = []
        now = now.addingTimeInterval(40)
        let same = await sync(libre3)
        XCTAssertEqual(same, .nothingNew)
        XCTAssertEqual(server.summary, [])
    }

    func testAnOldReadingIsNotSentAsCurrent() async {
        enable(at: 150)
        now = activation.addingTimeInterval(300 * 60)
        let all = readings(from: 60)
        now = activation.addingTimeInterval(310 * 60)
        let outcome = await engine.sync(sensor: libre3, phone: phone, readings: all)
        XCTAssertEqual(outcome, .uploaded(current: false, history: 31))
        XCTAssertEqual(entries(server.lastBody("/api/measurements"), "currentGlucoseEntries").count, 0)
    }

    func testAnotherDeviceOnTheAccountIsTakenOver() async {
        enable(at: 150)
        server.queued["POST /api/nisperson/getauthentication"] = [(200, #"{"status":20,"reason":"wrongDeviceForUser"}"#)]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .uploaded(current: true, history: 11))
        let auths = server.requests.indices.filter { server.requests[$0].url!.path.hasSuffix("getauthentication") }
        XCTAssertEqual(auths.map { server.body($0)["SetDevice"] as? Bool }, [false, true])
    }

    func testAStaleTokenSignsInAgain() async {
        enable(at: 150)
        _ = await sync(libre3)
        server.requests = []
        now = now.addingTimeInterval(60)
        server.queued["POST /api/measurements"] = [(200, #"{"status":20,"reason":"wrongDeviceInToken"}"#)]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .uploaded(current: true, history: 0))
        XCTAssertEqual(server.summary, ["POST /api/measurements", "POST /api/nisperson/getauthentication",
                                        "POST /api/measurements"])

        // a second refusal also reads the configuration again
        server.requests = []
        now = now.addingTimeInterval(60)
        server.queued["POST /api/measurements"] = [(200, #"{"status":20,"reason":"wrongDeviceInToken"}"#),
                                                   (200, #"{"status":20,"reason":"wrongDeviceInToken"}"#)]
        _ = await sync(libre3)
        XCTAssertEqual(server.summary, [
            "POST /api/measurements", "POST /api/nisperson/getauthentication", "POST /api/measurements",
            "GET /Payloads/Mobile/FSLibre3/Android/Assets/3.3.0/DE.json", "GET /libre3-config.json",
            "POST /api/nisperson/getauthentication", "POST /api/measurements",
        ])
    }

    func testALockedAccountIsLeftAloneForTheLockout() async {
        enable(at: 150)
        server.queued["POST /api/nisperson/getauthentication"] =
            [(200, #"{"status":429,"data":{"code":60,"data":{"lockout":600},"message":"locked"}}"#)]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .failed(.locked(seconds: 600)))
        server.requests = []
        now = now.addingTimeInterval(599)
        let early = await sync(libre3)
        XCTAssertEqual(early, .waiting)
        state.value.retry()
        let stillLocked = await sync(libre3)
        XCTAssertEqual(stillLocked, .waiting)
        XCTAssertEqual(server.summary, [])
        now = now.addingTimeInterval(2)
        let later = await sync(libre3)
        XCTAssertEqual(later, .uploaded(current: true, history: 13))
    }

    func testARefusedPasswordStopsUntilThePersonActs() async {
        enable(at: 150)
        server.queued["POST /api/nisperson/getauthentication"] = [(200, #"{"status":2,"reason":"wrongPassword"}"#)]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .failed(.signInRefused(status: 2, reason: "wrongPassword")))
        XCTAssertTrue(state.value.needsSignIn)
        server.requests = []
        now = now.addingTimeInterval(3600)
        let blocked = await sync(libre3)
        XCTAssertEqual(blocked, .needsSignIn)
        XCTAssertEqual(server.summary, [])
        state.value.retry()
        let retried = await sync(libre3)
        XCTAssertEqual(retried, .uploaded(current: true, history: 23))
    }

    func testAFailedUploadWaitsLongerEveryTime() async {
        enable(at: 150)
        server.offline = true
        var waits: [TimeInterval] = []
        for _ in 0 ..< 6 {
            let outcome = await sync(libre3)
            if case .failed(.network) = outcome {} else { XCTFail("\(outcome)") }
            let wait = state.value.nextAttempt!.timeIntervalSince(now)
            waits.append(wait)
            now = now.addingTimeInterval(wait)
        }
        XCTAssertEqual(waits, [60, 120, 240, 480, 900, 900])
        XCTAssertEqual(state.value.failures, 6)
        server.offline = false
        let recovered = await sync(libre3)
        // 45 minutes of waiting: every fifth minute from 150 to 245
        XCTAssertEqual(recovered, .uploaded(current: true, history: 20))
        XCTAssertEqual(state.value.failures, 0)
    }

    func testAServerErrorIsReportedAndRetriedLater() async {
        enable(at: 150)
        server.queued["POST /api/measurements"] = [(503, "")]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .failed(.http(503)))
        XCTAssertEqual(state.value.lastError, .http(503))
        XCTAssertNil(state.value.sensors["0H2TVZ0KQ"]?.cursor)
        XCTAssertEqual(state.value.sensors["0H2TVZ0KQ"]?.registered, true)
    }

    func testAnotherAccountStartsOver() async {
        enable(at: 150)
        _ = await sync(libre3)
        server.requests = []
        secrets.value = LibreViewSecrets(email: "other@example.com", password: "p")
        now = now.addingTimeInterval(60)
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .uploaded(current: true, history: 0))
        XCTAssertEqual(state.value.account, "other@example.com")
        XCTAssertEqual(server.summary.filter { $0 == "PUT /api/nisperson" }.count, 1)
        XCTAssertEqual(state.value.enabledSince, now)
    }

    func testTurningTheUploadOffWhileItRunsKeepsItOff() async {
        enable(at: 150)
        let store = state
        server.onRequest = { request in
            // the person turns the upload off while the request is on its way
            if request.url!.path == "/api/measurements" { store.value.disable() }
        }
        _ = await sync(libre3)
        XCTAssertNil(state.value.enabledSince)
        XCTAssertNil(state.value.sensors["0H2TVZ0KQ"]?.cursor)
    }

    func testASignInChangedWhileARequestRanGetsNothingOfTheOldSession() async {
        enable(at: 150)
        let store = secrets
        server.onRequest = { request in
            // the person signs in to another account while the sign-in of the first is on its way
            if request.url!.path.hasSuffix("getauthentication") {
                store.value = LibreViewSecrets(email: "other@example.com", password: "p")
            }
        }
        _ = await sync(libre3)
        XCTAssertEqual(store.value?.sessions, [:])
    }

    func testAnUnencryptedServerIsRefused() async {
        enable(at: 150)
        server.queued["GET /Payloads/Mobile/FSLibre3/Android/Assets/3.3.0/DE.json"] =
            [(200, #"{"Configuration":"http://fsll3.freestyleserver.com/libre3-config.json"}"#)]
        let outcome = await sync(libre3)
        XCTAssertEqual(outcome, .failed(.invalidResponse))
        XCTAssertEqual(server.summary.count, 1)
    }

    func testTheFirstLibre2Upload() async throws {
        enable(at: 150)
        let outcome = await sync(libre2)
        XCTAssertEqual(server.summary, [
            "GET /Payloads/Mobile/FSLibreLink/Android/Config/FSLibreLink_Android_2.10_GB_config.json",
            "POST /api/nisperson/getauthentication",
            "POST /api/nisperson/getAccountInfo",
            "PUT /api/nisperson",
            "POST /api/measurements",
        ])
        // enabled at minute 150 with readings to 200: the quarter hours 165 (158...172) and 180 (173...187) are whole
        XCTAssertEqual(outcome, .uploaded(current: true, history: 2))
        XCTAssertNil(server.requests[1].value(forHTTPHeaderField: "x-api-key"))
        XCTAssertEqual(server.requests[1].value(forHTTPHeaderField: "Abbott-ADC-App-Platform"),
                       "Android/14/FSLL/2.10.1.10406")
        XCTAssertEqual(server.requests[1].value(forHTTPHeaderField: "Accept-Language"), "uk-UA, uk;q=0.8")
        XCTAssertEqual(server.body(3)["DomainData"] as? String, "{\"activeSensor\":\"0M00009DHCR\"}")
        XCTAssertNil(server.requests[4].value(forHTTPHeaderField: "x-newyu-token"))

        let body = server.body(4)
        XCTAssertEqual(body["GatewayType"] as? String, "FSLibreLink.Android")
        let data = body["DeviceData"] as? [String: Any]
        XCTAssertEqual(data?["forceUpload"] as? Bool, false)
        let device = (data?["header"] as? [String: Any])?["device"] as? [String: Any]
        XCTAssertEqual(device?["modelName"] as? String, "com.freestylelibre.app.gb")
        XCTAssertEqual(device?["uniqueIdentifier"] as? String, "device-1")
        XCTAssertEqual((measurementLog(body)["device"] as? [String: Any])?["uniqueIdentifier"] as? String, "device-1")
        let settings = data?["deviceSettings"] as? [String: Any]
        XCTAssertEqual((settings?["miscellaneous"] as? [String: Any])?["isStreaming"] as? Bool, true)

        let current = entries(body, "currentGlucoseEntries")
        XCTAssertEqual((current.first?["recordNumber"] as? NSNumber)?.int64Value, 200 * 256)
        XCTAssertEqual(current.first?["valueInMgPerDl"] as? Int, 100 + 600 % 53)
        let extended = current.first?["extendedProperties"] as? [String: Any]
        XCTAssertEqual(extended?["isViewed"] as? String, "false")
        XCTAssertEqual(extended?["lowOutOfRange"] as? String, "false")
        XCTAssertEqual(extended?["highOutOfRange"] as? String, "false")

        let history = entries(body, "scheduledContinuousGlucoseEntries")
        XCTAssertEqual(history.map { ($0["recordNumber"] as? NSNumber)?.int64Value },
                       [Int64(-6917528866305212416) | 165, Int64(-6917528866305212416) | 180])
        let start = entries(body, "genericEntries")
        XCTAssertEqual(start.count, 1)
        XCTAssertEqual((start.first?["recordNumber"] as? NSNumber)?.int64Value, -6917528866305212416)
        XCTAssertEqual((start.first?["extendedProperties"] as? [String: Any])?["puckGen"] as? String, "3")
        XCTAssertEqual(state.value.sensors["0M00009DHCR"]?.cursor, 188)
        XCTAssertEqual(entries(body, "unscheduledContinuousGlucoseEntries").count, 0)
        XCTAssertEqual(measurementLog(body)["bloodGlucoseEntries"] as? [String], [])
    }

    func testOldSensorStatesAreForgotten() async {
        enable(at: 150)
        state.value.sensors["GONE"] = LibreViewSensorState(lastSeen: now.addingTimeInterval(-40 * 24 * 3600))
        _ = await sync(libre3)
        XCTAssertNil(state.value.sensors["GONE"])
        XCTAssertNotNil(state.value.sensors["0H2TVZ0KQ"])
    }

    func testTurningOnStartsTheHistoryAfresh() {
        state.value.sensors["0H2TVZ0KQ"] = LibreViewSensorState(registered: true, sensorStartSent: true, cursor: 12,
                                                                  lastCurrentMinute: 60, lastSeen: now)
        state.value.needsSignIn = true
        state.value.failures = 4
        state.value.nextAttempt = now
        state.value.enable(at: now)
        XCTAssertEqual(state.value.enabledSince, now)
        XCTAssertNil(state.value.sensors["0H2TVZ0KQ"]?.cursor)
        XCTAssertEqual(state.value.sensors["0H2TVZ0KQ"]?.registered, true)
        XCTAssertFalse(state.value.needsSignIn)
        XCTAssertEqual(state.value.failures, 0)
        XCTAssertNil(state.value.nextAttempt)
        state.value.disable()
        XCTAssertNil(state.value.enabledSince)
    }
}
