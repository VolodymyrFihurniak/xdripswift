//
//  NocturneTests.swift
//  xdripTests
//
//  Nocturne upload: address normalisation, time formats, record bodies, form encoding, requests, the sign-in
//  flow, the token renewal rules, the treatment planner and the sync engine over a fake transport and a fake data
//  source. Expected values of the pure helpers come from tools/nocturne_reference.py (a Python port of the same
//  logic with hashlib / urllib / zoneinfo), not from reading the code.
//

import XCTest
@testable import xdrip

/// Answers every request with `handler` and keeps the requests.
private final class FakeNocturneTransport: NocturneTransport {
    var handler: (URLRequest) -> (Int, String) = { _ in (200, "{}") }
    /// When set, every send throws it (a lost connection).
    var failure: Error?
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        requests.append(request)
        if let failure = failure { throw failure }
        let answer = handler(request)
        return (statusCode: answer.0, body: Data(answer.1.utf8))
    }

    func requests(path: String, method: String? = nil) -> [URLRequest] {
        requests.filter { $0.url?.path == path && (method == nil || $0.httpMethod == method) }
    }

    func bodyString(_ request: URLRequest) -> String {
        request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func jsonArray(_ request: URLRequest) -> [[String: Any]] {
        guard let body = request.httpBody,
              let object = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else { return [] }
        return object
    }

    static func jsonObject(_ request: URLRequest) -> [String: Any] {
        guard let body = request.httpBody,
              let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return [:] }
        return object
    }
}

@MainActor private final class FakeNocturneSource: NocturneDataSource {
    var allReadings: [NocturneReadingSample] = []
    var allCalibrations: [NocturneCalibrationSample] = []
    var allTreatments: [NocturneTreatmentSample] = []
    var status = NocturnePhoneStatus(batteryPercent: 87, charging: true)
    private(set) var readingQueries: [(after: Date, until: Date)] = []
    private(set) var calibrationQueries: [(after: Date, until: Date)] = []
    private(set) var treatmentQueries: [Date] = []

    func readings(after: Date, until: Date) -> [NocturneReadingSample] {
        readingQueries.append((after, until))
        return allReadings.filter { $0.date > after && $0.date <= until }
    }

    func calibrations(after: Date, until: Date) -> [NocturneCalibrationSample] {
        calibrationQueries.append((after, until))
        return allCalibrations.filter { $0.date > after && $0.date <= until }
    }

    func treatments(from: Date) -> [NocturneTreatmentSample] {
        treatmentQueries.append(from)
        return allTreatments.filter { $0.date >= from }
    }

    func phoneStatus() -> NocturnePhoneStatus { status }
}

private final class NocturneTestClock {
    var now: Date

    init(_ now: Date) { self.now = now }
}

private final class NocturneSleepLog {
    var values: [TimeInterval] = []
}

@MainActor final class NocturneTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let instance = "https://noc.example.com"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "NocturneTests")!
        defaults.removePersistentDomain(forName: "NocturneTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "NocturneTests")
    }

    // MARK: Helpers

    private func session(expiresAt: Date, refreshToken: String? = "refresh-1") -> NocturneSession {
        NocturneSession(accessToken: "access-1", refreshToken: refreshToken, accessExpiresAt: expiresAt, clientId: "client-1", instanceURL: instance)
    }

    private func makeStore(signedInUntil expiry: Date? = nil, refreshToken: String? = "refresh-1") -> NocturneStore {
        let store = NocturneStore(defaults: defaults, sessionStore: NocturneMemorySessionStore())
        if let expiry = expiry { store.saveSession(session(expiresAt: expiry, refreshToken: refreshToken)) }
        return store
    }

    private func expectedOwner() -> String { instance + "|client-1" }

    /// Which switches are on: only what a test needs, so the requests it counts are its own.
    private func switches(_ store: NocturneStore, readings: Bool = false, treatments: Bool = false, bgChecks: Bool = false,
                          calibrations: Bool = false, status: Bool = false, backfillDays: Int = 1) {
        var settings = store.settings
        settings.enabled = true
        settings.uploadReadings = readings
        settings.uploadTreatments = treatments
        settings.uploadBgChecks = bgChecks
        settings.uploadCalibrations = calibrations
        settings.uploadPhoneStatus = status
        settings.backfillDays = backfillDays
        store.settings = settings
    }

    private func standardHandler(bgCheckAnswer: String = "[]") -> (URLRequest) -> (Int, String) {
        return { request in
            let path = request.url?.path ?? ""
            let method = request.httpMethod ?? ""
            if path == "/api/oauth/token" {
                return (200, "{\"access_token\":\"access-2\",\"refresh_token\":\"refresh-2\",\"expires_in\":3600}")
            }
            if method == "POST" && path.hasSuffix("/bulk") { return (200, path.contains("bg-checks") ? bgCheckAnswer : "[]") }
            if method == "POST" && path == "/api/v4/device-status/uploader" { return (200, "{}") }
            if method == "DELETE" { return (200, "{}") }
            return (404, "{}")
        }
    }

    private func engine(store: NocturneStore, transport: FakeNocturneTransport, source: FakeNocturneSource, clock: NocturneTestClock) -> NocturneSyncEngine {
        NocturneSyncEngine(store: store, client: NocturneClient(transport: transport), source: source,
                           timeZone: { TimeZone(identifier: "Europe/Berlin")! }, clock: { clock.now })
    }

    private func readings(count: Int, endingAt end: Date, idPrefix: String = "r") -> [NocturneReadingSample] {
        var result: [NocturneReadingSample] = []
        for index in 0..<count {
            let date = end.addingTimeInterval(-Double(count - index) * 60)
            result.append(NocturneReadingSample(id: idPrefix + String(index), date: date, mgdl: 100 + Double(index % 50), slope: 0,
                                                slopeHidden: false, device: nil, rawValue: 0))
        }
        return result
    }

    private func treatment(_ id: String, _ kind: NocturneTreatmentKind, value: Double = 0, notes: String? = nil, minutesAgo: Double = 10,
                           eventType: String? = nil) -> NocturneTreatmentSample {
        NocturneTreatmentSample(id: id, date: t0.addingTimeInterval(-minutesAgo * 60), kind: kind, value: value, notes: notes, nightscoutEventType: eventType)
    }

    /// A ledger the engine keeps. It belongs to the instance and client of the session: a run that finds another owner
    /// in the state forgets the ledger and starts over, so a test that seeds a ledger must seed the owner too.
    private func seedLedger(_ entries: [String: NocturneLedgerEntry], in store: NocturneStore) {
        store.updateState { $0.owner = expectedOwner() }
        store.ledger = entries
    }

    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    private var sampleTime: Date { Date(timeIntervalSince1970: 1_700_000_000.5) }

    /// The record as Nocturne would read it, compared with the JSON that tools/nocturne_reference.py printed.
    private func assertRecord(_ record: [String: Any]?, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let record = record else { return XCTFail("no record, expected " + expected, file: file, line: line) }
        let sent = try? JSONSerialization.jsonObject(with: NocturneEncoding.data(record))
        let wanted = try? JSONSerialization.jsonObject(with: Data(expected.utf8))
        XCTAssertEqual(sent as? NSDictionary, wanted as? NSDictionary, file: file, line: line)
    }

    private func treatmentRecord(_ sample: NocturneTreatmentSample) -> [String: Any]? {
        NocturneRecordBuilder(timeZone: berlin).treatment(sample)
    }

    // MARK: Address

    func testInstanceAddresses() {
        let cases: [(String, String?)] = [
            ("nocturne.example.com", "https://nocturne.example.com"),
            (" https://nocturne.example.com/ ", "https://nocturne.example.com"),
            ("http://nocturne.example.com/", "https://nocturne.example.com"),
            ("http://192.168.1.5:1612", "http://192.168.1.5:1612"),
            ("http://172.20.0.1", "http://172.20.0.1"),
            ("http://172.32.0.1", "https://172.32.0.1"),
            ("http://[::1]:8080", "http://[::1]:8080"),
            ("http://[2001:db8::1]:8080", "https://[2001:db8::1]:8080"),
            ("http://localhost:1612/", "http://localhost:1612"),
            ("http://nas.local/nocturne/", "http://nas.local/nocturne"),
            ("https://example.com:8443/prefix//", "https://example.com:8443/prefix"),
            ("ftp://example.com", nil),
            ("", nil),
            ("   ", nil),
            ("https://", nil),
            ("https://example.com?x=1", nil)
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(NocturneInstance.baseURL(from: typed), expected, "typed: " + typed)
        }
        XCTAssertEqual(NocturneInstance.extractHost("[2001:db8::1]:8080/x"), "[2001:db8::1]")
        XCTAssertEqual(NocturneInstance.extractHost("example.com:80/x"), "example.com")
        XCTAssertEqual(NocturneInstance.extractHost("example.com"), "example.com")
    }

    // MARK: Time and ids

    func testTimeFormats() {
        let berlinTime = NocturneTimeFormatter(timeZone: berlin)
        let winter = Date(timeIntervalSince1970: 1_700_000_000.5)
        XCTAssertEqual(berlinTime.utc(winter), "2023-11-14T22:13:20.500Z")
        XCTAssertEqual(berlinTime.offsetMinutes(winter), 60)
        let summer = Date(timeIntervalSince1970: 1_720_000_000.25)
        XCTAssertEqual(berlinTime.utc(summer), "2024-07-03T09:46:40.250Z")
        XCTAssertEqual(berlinTime.offsetMinutes(summer), 120)
        let newYork = NocturneTimeFormatter(timeZone: TimeZone(identifier: "America/New_York")!)
        let whole = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(newYork.utc(whole), "2023-11-14T22:13:20.000Z")
        XCTAssertEqual(newYork.offsetMinutes(whole), -300)
    }

    func testTreatmentSyncIdentifierIsAHashOfTheStoreAddress() {
        let uri = "x-coredata://11111111-2222-3333-4444-555555555555/TreatmentEntry/p42"
        XCTAssertEqual(NocturneOrigin.treatmentId(objectURI: uri), "xd-0c0f91d0ef1ab97b0d8291ab3e008cb2")
        XCTAssertEqual(NocturneOrigin.treatmentId(objectURI: uri + "1"), "xd-6f0f6897881f1eefce4a21e775fbdb6c")
    }

    // MARK: Records

    func testTrendNames() {
        let builder = NocturneRecordBuilder(timeZone: berlin)
        let expected: [(Double, String)] = [
            (-4, "DoubleDown"), (-3.5, "DoubleDown"), (-2.5, "SingleDown"), (-1.5, "FortyFiveDown"), (0, "Flat"), (1, "Flat"),
            (1.5, "FortyFiveUp"), (3, "SingleUp"), (5, "DoubleUp"), (50, "None")
        ]
        for (perMinute, name) in expected {
            let sample = NocturneReadingSample(id: "r", date: sampleTime, mgdl: 100, slope: perMinute / 60_000, slopeHidden: false, device: nil, rawValue: 0)
            XCTAssertEqual(builder.sensorGlucose(sample)?["direction"] as? String, name, "slope per minute: " + String(perMinute))
        }
        XCTAssertEqual(NocturneDirection.name(forSlopeName: "NOT COMPUTABLE"), "NotComputable")
        XCTAssertEqual(NocturneDirection.name(forSlopeName: "OUT OF RANGE"), "RateOutOfRange")
        XCTAssertEqual(NocturneDirection.name(forSlopeName: "NONE"), "None")
        XCTAssertEqual(NocturneDirection.name(forSlopeName: "Flat"), "Flat")
        XCTAssertNil(NocturneDirection.name(forSlopeName: "garbage"))
    }

    func testSensorGlucoseRecord() {
        let builder = NocturneRecordBuilder(timeZone: berlin)
        let sample = NocturneReadingSample(id: "r1", date: sampleTime, mgdl: 123.456, slope: 1.5 / 60_000, slopeHidden: false,
                                           device: "Dexcom G6", rawValue: 118.123)
        assertRecord(builder.sensorGlucose(sample),
                     "{\"app\":\"xDrip4iOS\",\"dataSource\":\"xdrip4ios\",\"delta\":7.5,\"device\":\"Dexcom G6\",\"direction\":\"FortyFiveUp\","
                     + "\"filtered\":118123,\"mgdl\":123.46,\"syncIdentifier\":\"r1\",\"timestamp\":\"2023-11-14T22:13:20.500Z\","
                     + "\"trendRate\":1.5,\"unfiltered\":118123,\"utcOffset\":60}")
        let hidden = NocturneReadingSample(id: "r2", date: sampleTime, mgdl: 123.456, slope: 1.5 / 60_000, slopeHidden: true, device: nil, rawValue: 0)
        assertRecord(builder.sensorGlucose(hidden),
                     "{\"app\":\"xDrip4iOS\",\"dataSource\":\"xdrip4ios\",\"device\":\"xDrip4iOS\",\"direction\":\"NotComputable\","
                     + "\"mgdl\":123.46,\"syncIdentifier\":\"r2\",\"timestamp\":\"2023-11-14T22:13:20.500Z\",\"utcOffset\":60}")
    }

    func testValuesNocturneWouldRefuseAreLeftOut() {
        let builder = NocturneRecordBuilder(timeZone: berlin)
        func sample(_ id: String, _ mgdl: Double) -> NocturneReadingSample {
            NocturneReadingSample(id: id, date: sampleTime, mgdl: mgdl, slope: 0, slopeHidden: false, device: nil, rawValue: 0)
        }
        XCTAssertNil(builder.sensorGlucose(sample("a", 0)))
        XCTAssertNil(builder.sensorGlucose(sample("a", -5)))
        XCTAssertNil(builder.sensorGlucose(sample("a", 10_000.5)))
        XCTAssertNil(builder.sensorGlucose(sample("", 100)))
        XCTAssertNotNil(builder.sensorGlucose(sample("a", 10_000)))
        let built = builder.readings([sample("a", 100), sample("b", 0), sample("c", 120)])
        XCTAssertEqual(built.records.count, 2)
        XCTAssertEqual(built.skipped, 1)
    }

    func testCalibrationRecord() {
        let builder = NocturneRecordBuilder(timeZone: berlin)
        assertRecord(builder.calibration(NocturneCalibrationSample(id: "c1", date: sampleTime, slope: 0.95, intercept: -4.5, device: nil)),
                     "{\"app\":\"xDrip4iOS\",\"dataSource\":\"xdrip4ios\",\"device\":\"xDrip4iOS\",\"intercept\":-4.5,\"slope\":0.95,"
                     + "\"timestamp\":\"2023-11-14T22:13:20.500Z\",\"utcOffset\":60}")
        XCTAssertNil(builder.calibration(NocturneCalibrationSample(id: "c2", date: sampleTime, slope: 0, intercept: 1, device: nil)))
    }

    func testTreatmentRecords() {
        let stamp = "\"timestamp\":\"2023-11-14T22:13:20.500Z\",\"utcOffset\":60"
        let common = "\"app\":\"xDrip4iOS\",\"dataSource\":\"xdrip4ios\",\"device\":\"xDrip4iOS\""
        func sample(_ kind: NocturneTreatmentKind, _ value: Double, _ notes: String? = nil, eventType: String? = nil) -> NocturneTreatmentSample {
            NocturneTreatmentSample(id: "xd-1", date: sampleTime, kind: kind, value: value, notes: notes, nightscoutEventType: eventType)
        }
        assertRecord(treatmentRecord(sample(.bolus, 2.5, "NovoRapid\nmeal")),
                     "{" + common + ",\"insulin\":2.5,\"insulinType\":\"NovoRapid\",\"kind\":\"Manual\",\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.bolus, 2.5, "manual")),
                     "{" + common + ",\"insulin\":2.5,\"kind\":\"Manual\",\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.carbs, 45, "P:20 F:15")),
                     "{" + common + ",\"carbs\":45,\"fatGrams\":15,\"proteinGrams\":20,\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.carbs, 30)),
                     "{" + common + ",\"carbs\":30,\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.basalInjection, 18, "Tresiba")),
                     "{" + common + ",\"notes\":\"Tresiba\",\"syncIdentifier\":\"xd-1\"," + stamp + ",\"units\":18}")
        assertRecord(treatmentRecord(sample(.bgCheck, 104.4)),
                     "{" + common + ",\"glucose\":104.4,\"glucoseType\":\"Finger\",\"syncIdentifier\":\"xd-1\"," + stamp + ",\"units\":\"MgDl\"}")
        assertRecord(treatmentRecord(sample(.note, 0, "Walked the dog")),
                     "{" + common + ",\"eventType\":\"Note\",\"isAnnouncement\":false,\"syncIdentifier\":\"xd-1\",\"text\":\"Walked the dog\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.note, 0, "Pizza", eventType: "Announcement")),
                     "{" + common + ",\"eventType\":\"Announcement\",\"isAnnouncement\":true,\"syncIdentifier\":\"xd-1\",\"text\":\"Pizza\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.sensorStart, 0)),
                     "{" + common + ",\"eventType\":\"SensorStart\",\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.siteChange, 0, "left arm")),
                     "{" + common + ",\"eventType\":\"SiteChange\",\"notes\":\"left arm\",\"syncIdentifier\":\"xd-1\"," + stamp + "}")
        assertRecord(treatmentRecord(sample(.pumpBatteryChange, 0)),
                     "{" + common + ",\"eventType\":\"PumpBatteryChange\",\"syncIdentifier\":\"xd-1\"," + stamp + "}")
    }

    func testTreatmentsWithNothingToSendAreLeftOut() {
        XCTAssertNil(treatmentRecord(NocturneTreatmentSample(id: "x", date: sampleTime, kind: .bolus, value: 0, notes: nil, nightscoutEventType: nil)))
        XCTAssertNil(treatmentRecord(NocturneTreatmentSample(id: "x", date: sampleTime, kind: .carbs, value: -1, notes: nil, nightscoutEventType: nil)))
        XCTAssertNil(treatmentRecord(NocturneTreatmentSample(id: "x", date: sampleTime, kind: .bgCheck, value: 0, notes: nil, nightscoutEventType: nil)))
        XCTAssertNil(treatmentRecord(NocturneTreatmentSample(id: "x", date: sampleTime, kind: .note, value: 0, notes: "  ", nightscoutEventType: nil)))
        XCTAssertNil(treatmentRecord(NocturneTreatmentSample(id: "", date: sampleTime, kind: .bolus, value: 1, notes: nil, nightscoutEventType: nil)))
    }

    func testPhoneStatusRecord() {
        let builder = NocturneRecordBuilder(timeZone: berlin)
        let common = "\"app\":\"xDrip4iOS\",\"dataSource\":\"xdrip4ios\",\"device\":\"xDrip4iOS\""
        let stamp = "\"timestamp\":\"2023-11-14T22:13:20.500Z\",\"type\":\"phone\",\"utcOffset\":60"
        assertRecord(builder.phoneStatus(NocturnePhoneStatus(batteryPercent: 87, charging: true), at: sampleTime),
                     "{" + common + ",\"battery\":87,\"isCharging\":true," + stamp + "}")
        assertRecord(builder.phoneStatus(NocturnePhoneStatus(batteryPercent: nil, charging: false), at: sampleTime),
                     "{" + common + ",\"isCharging\":false," + stamp + "}")
        assertRecord(builder.phoneStatus(NocturnePhoneStatus(batteryPercent: 250, charging: false), at: sampleTime),
                     "{" + common + ",\"battery\":100,\"isCharging\":false," + stamp + "}")
    }

    func testRecordsAreEncodedWithSortedKeysAndFingerprinted() {
        let record: [String: Any] = ["path": "a/b", "n": 3, "mgdl": 120.5, "app": "xDrip4iOS"]
        XCTAssertEqual(String(data: NocturneEncoding.data(record), encoding: .utf8), "{\"app\":\"xDrip4iOS\",\"mgdl\":120.5,\"n\":3,\"path\":\"a/b\"}")
        XCTAssertEqual(NocturneEncoding.fingerprint(record), "931a14d981f56663ba5cd5e4ca7a2bc4f425b3a0fa3be722ded2b0f858ef873d")
        XCTAssertEqual(String(data: NocturneEncoding.body([record, ["z": 1]]), encoding: .utf8),
                       "[{\"app\":\"xDrip4iOS\",\"mgdl\":120.5,\"n\":3,\"path\":\"a/b\"},{\"z\":1}]")
        var changed = record
        changed["n"] = 4
        XCTAssertNotEqual(NocturneEncoding.fingerprint(changed), NocturneEncoding.fingerprint(record))
    }

    func testRouterSkipsWhatCameFromNightscoutAndWhatNocturneHasNoRecordFor() {
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .Insulin, enteredBy: "xDrip4iOS"), .bolus)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .Carbs, enteredBy: nil), .carbs)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .BgCheck, enteredBy: nil), .bgCheck)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .BasalInjection, enteredBy: nil), .basalInjection)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .Note, enteredBy: nil), .note)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .SensorStart, enteredBy: nil), .sensorStart)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .SiteChange, enteredBy: nil), .siteChange)
        XCTAssertEqual(NocturneTreatmentRouter.kind(for: .PumpBatteryChange, enteredBy: nil), .pumpBatteryChange)
        XCTAssertNil(NocturneTreatmentRouter.kind(for: .Insulin, enteredBy: "Loop via Nightscout"))
        XCTAssertNil(NocturneTreatmentRouter.kind(for: .Carbs, enteredBy: "Nightscout Loader"))
        XCTAssertNil(NocturneTreatmentRouter.kind(for: .Exercise, enteredBy: nil))
        XCTAssertNil(NocturneTreatmentRouter.kind(for: .Basal, enteredBy: nil))
        XCTAssertNil(NocturneTreatmentRouter.kind(for: .AutomaticBasal, enteredBy: nil))
    }

    func testBatchesHoldAtMostTheLimit() {
        let records = (0..<2500).map { ["i": $0] as [String: Any] }
        XCTAssertEqual(NocturneBatcher.batches(records).map { $0.count }, [1000, 1000, 500])
        XCTAssertEqual(NocturneBatcher.batches(Array(records.prefix(1000))).map { $0.count }, [1000])
        XCTAssertTrue(NocturneBatcher.batches([]).isEmpty)
    }

    // MARK: Requests

    func testFormEncoding() {
        XCTAssertEqual(NocturneForm.escape("a b&c=d/\u{00e9}~-._"), "a%20b%26c%3Dd%2F%C3%A9~-._")
    }

    func testSignInRequests() {
        let device = NocturneRequests.deviceAuthorization(base: instance, clientId: "cid-1")
        XCTAssertEqual(device?.url?.absoluteString, instance + "/api/oauth/device")
        XCTAssertEqual(device?.httpMethod, "POST")
        XCTAssertEqual(device?.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(device?.value(forHTTPHeaderField: "Origin"), instance)
        XCTAssertEqual(device?.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(device?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(device?.httpBody.flatMap { String(data: $0, encoding: .utf8) },
                       "client_id=cid-1&scope=glucose.readwrite%20treatments.readwrite%20devices.readwrite")
        let token = NocturneRequests.deviceToken(base: instance, clientId: "cid-1", deviceCode: "dev%20code")
        XCTAssertEqual(token?.httpBody.flatMap { String(data: $0, encoding: .utf8) },
                       "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&client_id=cid-1&device_code=dev%2520code")
        let refresh = NocturneRequests.refresh(base: instance, clientId: "cid-1", refreshToken: "r 1")
        XCTAssertEqual(refresh?.url?.path, "/api/oauth/token")
        XCTAssertEqual(refresh?.httpBody.flatMap { String(data: $0, encoding: .utf8) }, "grant_type=refresh_token&client_id=cid-1&refresh_token=r%201")
        let revoke = NocturneRequests.revoke(base: instance, refreshToken: "ref-1")
        XCTAssertEqual(revoke?.url?.path, "/api/oauth/revoke")
        XCTAssertEqual(revoke?.httpBody.flatMap { String(data: $0, encoding: .utf8) }, "token=ref-1&token_type_hint=refresh_token")
        let register = NocturneRequests.register(base: instance)
        XCTAssertEqual(register?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = register?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        XCTAssertEqual(body?["client_name"] as? String, "xDrip4iOS")
        XCTAssertEqual(body?["software_id"] as? String, "org.xdrip4ios.xdripswift")
        XCTAssertEqual(body?["redirect_uris"] as? [String], ["org.xdrip4ios.xdripswift://oauth/callback"])
    }

    func testDataRequests() {
        let body = Data("[]".utf8)
        let readings = NocturneRequests.bulk(base: instance, endpoint: .sensorGlucose, body: body, token: "tok")
        XCTAssertEqual(readings?.url?.absoluteString, instance + "/api/v4/glucose/sensor/bulk")
        XCTAssertEqual(readings?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(readings?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .calibration, body: body, token: "t")?.url?.path, "/api/v4/glucose/calibrations/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .bgCheck, body: body, token: "t")?.url?.path, "/api/v4/observations/bg-checks/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .bolus, body: body, token: "t")?.url?.path, "/api/v4/insulin/boluses/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .basalInjection, body: body, token: "t")?.url?.path, "/api/v4/insulin/basal-injections/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .carbIntake, body: body, token: "t")?.url?.path, "/api/v4/nutrition/carbs/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .note, body: body, token: "t")?.url?.path, "/api/v4/observations/notes/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .deviceEvent, body: body, token: "t")?.url?.path, "/api/v4/observations/device-events/bulk")
        XCTAssertEqual(NocturneRequests.bulk(base: instance, endpoint: .uploaderSnapshot, body: body, token: "t")?.url?.path, "/api/v4/device-status/uploader")

        let bySync = NocturneRequests.deleteBySyncIdentifier(base: instance, endpoint: .bolus, syncIdentifier: "xd-1", token: "tok")
        XCTAssertEqual(bySync?.httpMethod, "DELETE")
        XCTAssertEqual(bySync?.url?.path, "/api/v4/insulin/boluses/by-sync-id")
        XCTAssertEqual(bySync?.url?.query, "dataSource=xdrip4ios&syncIdentifier=xd-1")
        XCTAssertNil(NocturneRequests.deleteBySyncIdentifier(base: instance, endpoint: .bgCheck, syncIdentifier: "xd-1", token: "tok"))
        let byId = NocturneRequests.deleteById(base: instance, endpoint: .bgCheck, id: "srv 9", token: "tok")
        XCTAssertEqual(byId?.httpMethod, "DELETE")
        XCTAssertEqual(byId?.url?.absoluteString, instance + "/api/v4/observations/bg-checks/srv%209")
    }

    // MARK: Windows and planner

    func testWindowStart() {
        let now = t0
        XCTAssertEqual(NocturneWindow.start(cursor: nil, now: now, backfillDays: 14, overlap: 1200).timeIntervalSince(now), -1_209_600)
        XCTAssertEqual(NocturneWindow.start(cursor: nil, now: now, backfillDays: 30, overlap: 0).timeIntervalSince(now), -2_592_000)
        XCTAssertEqual(NocturneWindow.start(cursor: now.addingTimeInterval(-600), now: now, backfillDays: 14, overlap: 1200).timeIntervalSince(now), -1800)
        XCTAssertEqual(NocturneWindow.start(cursor: now.addingTimeInterval(-600), now: now, backfillDays: 14, overlap: 10_800).timeIntervalSince(now), -11_400)
        XCTAssertEqual(NocturneWindow.start(cursor: now.addingTimeInterval(600), now: now, backfillDays: 14, overlap: 1200).timeIntervalSince(now), -1200)
        XCTAssertEqual(NocturneWindow.start(cursor: now.addingTimeInterval(-100 * 86_400), now: now, backfillDays: 14, overlap: 1200).timeIntervalSince(now), -5_184_000)
    }

    func testWindowChunks() {
        let pieces = NocturneWindow.chunks(start: t0.addingTimeInterval(-2.5 * 86_400), end: t0)
        XCTAssertEqual(pieces.map { $0.from.timeIntervalSince(t0) }, [-216_000, -129_600, -43_200])
        XCTAssertEqual(pieces.map { $0.to.timeIntervalSince(t0) }, [-129_600, -43_200, 0])
        XCTAssertTrue(NocturneWindow.chunks(start: t0, end: t0).isEmpty)
        XCTAssertTrue(NocturneWindow.chunks(start: t0, end: t0.addingTimeInterval(-1)).isEmpty)
    }

    func testPlannerSendsNewAndChangedAndDeletesWhatIsGone() {
        let now = t0
        let window = now.addingTimeInterval(-14 * 86_400)
        func entry(_ kind: NocturneTreatmentKind, _ fingerprint: String, _ age: TimeInterval) -> NocturneLedgerEntry {
            NocturneLedgerEntry(kind: kind, fingerprint: fingerprint, date: now.addingTimeInterval(-age), serverId: nil)
        }
        let ledger: [String: NocturneLedgerEntry] = [
            "a": entry(.bolus, "fa", 100), "b": entry(.carbs, "fb", 200), "c": entry(.bolus, "fc", 300),
            "d": entry(.bgCheck, "fd", 400), "old": entry(.bolus, "fo", 20 * 86_400), "e": entry(.note, "fe", 500)
        ]
        let current = [
            NocturneTreatmentPlanner.Current(id: "a", kind: .bolus, fingerprint: "fa"),
            NocturneTreatmentPlanner.Current(id: "b", kind: .carbs, fingerprint: "CHANGED"),
            NocturneTreatmentPlanner.Current(id: "c", kind: .carbs, fingerprint: "fc"),
            NocturneTreatmentPlanner.Current(id: "n", kind: .bolus, fingerprint: "fn")
        ]
        let all = NocturneTreatmentPlanner.plan(current: current, ledger: ledger, windowStart: window, activeKinds: [.bolus, .carbs, .bgCheck, .note])
        XCTAssertEqual(all.upserts, ["b", "c", "n"])
        XCTAssertEqual(all.deletions.map { $0.id }, ["e", "d", "c"])
        // a kind that is switched off is never deleted
        let some = NocturneTreatmentPlanner.plan(current: current, ledger: ledger, windowStart: window, activeKinds: [.bolus, .carbs])
        XCTAssertEqual(some.upserts, ["b", "c", "n"])
        XCTAssertEqual(some.deletions.map { $0.id }, ["c"])
        let kept = NocturneTreatmentPlanner.pruned(ledger, windowStart: window)
        XCTAssertNil(kept["old"])
        XCTAssertEqual(Set(kept.keys), ["a", "b", "c", "d", "e"])
    }

    // MARK: Answers

    func testTokenAnswers() {
        let now = t0
        let full = NocturneOAuthParser.tokens(from: Data("{\"access_token\":\"a\",\"refresh_token\":\"r\",\"expires_in\":3600}".utf8), now: now, fallbackRefreshToken: nil)
        XCTAssertEqual(full, NocturneTokens(accessToken: "a", refreshToken: "r", expiresAt: now.addingTimeInterval(3600)))
        let rotated = NocturneOAuthParser.tokens(from: Data("{\"access_token\":\"a2\",\"expires_in\":60}".utf8), now: now, fallbackRefreshToken: "old")
        XCTAssertEqual(rotated?.refreshToken, "old")
        let emptyRefresh = NocturneOAuthParser.tokens(from: Data("{\"access_token\":\"a2\",\"refresh_token\":\"\",\"expires_in\":60}".utf8), now: now, fallbackRefreshToken: "old")
        XCTAssertEqual(emptyRefresh?.refreshToken, "old")
        XCTAssertNil(NocturneOAuthParser.tokens(from: Data("{\"expires_in\":60}".utf8), now: now, fallbackRefreshToken: nil))
        XCTAssertNil(NocturneOAuthParser.tokens(from: Data("<html>".utf8), now: now, fallbackRefreshToken: nil))
        XCTAssertEqual(NocturneOAuthParser.errorCode(from: Data("{\"error\":\"invalid_grant\"}".utf8)), "invalid_grant")
        XCTAssertEqual(NocturneOAuthParser.errorCode(from: Data("Forbidden".utf8)), "")
        XCTAssertEqual(NocturneOAuthParser.clientId(from: Data("{\"client_id\":\"cid\"}".utf8)), "cid")
        XCTAssertNil(NocturneOAuthParser.clientId(from: Data("{}".utf8)))
    }

    func testDeviceAuthorizationAnswer() {
        let answer = "{\"device_code\":\"dev\",\"user_code\":\"ABCD-EFGH\",\"verification_uri\":\"https://noc.example.com/oauth/device\","
            + "\"verification_uri_complete\":\"https://noc.example.com/oauth/device?user_code=ABCD-EFGH\",\"expires_in\":600,\"interval\":7}"
        let parsed = NocturneOAuthParser.deviceAuthorization(from: Data(answer.utf8))
        XCTAssertEqual(parsed?.userCode, "ABCD-EFGH")
        XCTAssertEqual(parsed?.expiresIn, 600)
        XCTAssertEqual(parsed?.interval, 7)
        XCTAssertEqual(parsed?.approvalURL?.absoluteString, "https://noc.example.com/oauth/device?user_code=ABCD-EFGH")
        // no complete address, no expiry, no interval: xDrip+'s fallbacks (5 minutes, 5 seconds)
        let bare = NocturneOAuthParser.deviceAuthorization(
            from: Data("{\"device_code\":\"d\",\"user_code\":\"U\",\"verification_uri\":\"https://noc.example.com/device\"}".utf8))
        XCTAssertEqual(bare?.expiresIn, 300)
        XCTAssertEqual(bare?.interval, 5)
        XCTAssertEqual(bare?.approvalURL?.absoluteString, "https://noc.example.com/device")
        XCTAssertNil(NocturneOAuthParser.deviceAuthorization(from: Data("{\"device_code\":\"d\"}".utf8)))
    }

    func testErrorText() {
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data("{\"title\":\"Bad\",\"detail\":\"mgdl is not valid\"}".utf8), status: 400), "mgdl is not valid")
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data("{\"title\":\"Bad Request\"}".utf8), status: 400), "Bad Request")
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data("{\"error\":\"invalid_grant\",\"error_description\":\"expired\"}".utf8), status: 400), "expired")
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data("  Forbidden \n".utf8), status: 403), "Forbidden")
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data(), status: 502), "HTTP 502")
        XCTAssertEqual(NocturneResponseParser.errorText(from: Data(String(repeating: "x", count: 500).utf8), status: 500).count, 200)
    }

    func testIdsOfWrittenRecords() {
        let answer = "[{\"syncIdentifier\":\"xd-1\",\"id\":\"srv-1\"},{\"syncIdentifier\":\"xd-2\"},{\"id\":\"srv-3\"},{\"syncIdentifier\":\"xd-4\",\"id\":\"srv-4\"}]"
        XCTAssertEqual(NocturneResponseParser.idsBySyncIdentifier(Data(answer.utf8)), ["xd-1": "srv-1", "xd-4": "srv-4"])
        XCTAssertTrue(NocturneResponseParser.idsBySyncIdentifier(Data("{}".utf8)).isEmpty)
    }

    func testFailuresThatEndARun() {
        XCTAssertTrue(NocturneFailure.notSignedIn.endsRun)
        XCTAssertTrue(NocturneFailure.signedOut.endsRun)
        XCTAssertTrue(NocturneFailure.cancelled.endsRun)
        XCTAssertTrue(NocturneFailure.unauthorized.endsRun)
        XCTAssertFalse(NocturneFailure.http(500, "x").endsRun)
        XCTAssertFalse(NocturneFailure.network("x").endsRun)
        XCTAssertFalse(NocturneFailure.invalid("x").endsRun)
    }

    // MARK: Settings and state

    func testSettingsDefaultsAndRoundTrip() {
        let store = makeStore()
        let fresh = store.settings
        XCTAssertFalse(fresh.enabled)
        XCTAssertEqual(fresh.instanceURL, "")
        XCTAssertTrue(fresh.uploadReadings)
        XCTAssertTrue(fresh.uploadTreatments)
        XCTAssertTrue(fresh.uploadBgChecks)
        XCTAssertFalse(fresh.uploadCalibrations)
        XCTAssertFalse(fresh.uploadPhoneStatus)
        XCTAssertEqual(fresh.backfillDays, 14)
        var changed = fresh
        changed.enabled = true
        changed.instanceURL = instance
        changed.uploadReadings = false
        changed.uploadCalibrations = true
        changed.backfillDays = 7
        store.settings = changed
        XCTAssertEqual(store.settings, changed)
        // a value that is no choice falls back to the default
        defaults.set(5, forKey: "nocturneBackfillDays")
        XCTAssertEqual(store.settings.backfillDays, 14)
    }

    func testTreatmentKindsFollowTheSwitches() {
        var settings = NocturneSettings()
        XCTAssertEqual(settings.activeTreatmentKinds, [.bolus, .carbs, .basalInjection, .note, .sensorStart, .siteChange, .pumpBatteryChange, .bgCheck])
        settings.uploadBgChecks = false
        XCTAssertFalse(settings.activeTreatmentKinds.contains(.bgCheck))
        XCTAssertTrue(settings.activeTreatmentKinds.contains(.bolus))
        settings.uploadTreatments = false
        XCTAssertTrue(settings.activeTreatmentKinds.isEmpty)
        settings.uploadBgChecks = true
        XCTAssertEqual(settings.activeTreatmentKinds, [.bgCheck])
    }

    func testStateLedgerAndSignOut() {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        var settings = store.settings
        settings.enabled = true
        settings.instanceURL = instance
        store.settings = settings
        store.registration = NocturneRegistration(instanceURL: instance, clientId: "client-1")
        store.updateState { state in
            state.owner = expectedOwner()
            state.readingCursor = t0
            state.uploadedCount = 5
            state.lastError = "x"
        }
        store.ledger = ["xd-1": NocturneLedgerEntry(kind: .bolus, fingerprint: "f", date: t0, serverId: nil)]
        XCTAssertEqual(store.state.readingCursor, t0)
        XCTAssertEqual(store.state.uploadedCount, 5)
        XCTAssertEqual(store.ledger["xd-1"]?.kind, .bolus)
        XCTAssertEqual(store.registration?.clientId, "client-1")

        store.signOut()
        XCTAssertNil(store.session)
        XCTAssertNil(store.registration)
        XCTAssertEqual(store.state, NocturneState())
        XCTAssertTrue(store.ledger.isEmpty)
        // the person's choices stay
        XCTAssertTrue(store.settings.enabled)
        XCTAssertEqual(store.settings.instanceURL, instance)
    }

    // MARK: Client

    func testRegistration() async {
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (201, "{\"client_id\":\"cid-9\"}") }
        let client = NocturneClient(transport: transport)
        let id = try? await client.register(base: instance)
        XCTAssertEqual(id, "cid-9")
        transport.handler = { _ in (500, "boom") }
        do {
            _ = try await client.register(base: instance)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .http(500, "boom"))
        }
        transport.handler = { _ in (200, "{}") }
        do {
            _ = try await client.register(base: instance)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .invalid(NocturneTexts.text("failureNoClient", "Nocturne did not issue a client.")))
        }
    }

    func testPollAnswers() async {
        let transport = FakeNocturneTransport()
        let client = NocturneClient(transport: transport)
        func poll(_ status: Int, _ body: String) async -> NocturnePollResult? {
            transport.handler = { _ in (status, body) }
            return try? await client.pollToken(base: instance, clientId: "c", deviceCode: "d", now: t0)
        }
        let pending = await poll(400, "{\"error\":\"authorization_pending\"}")
        XCTAssertEqual(pending, .pending)
        let slow = await poll(400, "{\"error\":\"slow_down\"}")
        XCTAssertEqual(slow, .slowDown)
        let expired = await poll(400, "{\"error\":\"expired_token\"}")
        XCTAssertEqual(expired, .expired)
        let denied = await poll(400, "{\"error\":\"access_denied\"}")
        XCTAssertEqual(denied, .denied("access_denied"))
        let unknown = await poll(400, "")
        XCTAssertEqual(unknown, .denied("HTTP 400"))
        let serverError = await poll(502, "<html>bad gateway</html>")
        XCTAssertEqual(serverError, .pending)
        let granted = await poll(200, "{\"access_token\":\"a\",\"refresh_token\":\"r\",\"expires_in\":3600}")
        XCTAssertEqual(granted, .success(NocturneTokens(accessToken: "a", refreshToken: "r", expiresAt: t0.addingTimeInterval(3600))))
        // a lost connection is "not yet": the person may have approved just now
        transport.failure = URLError(.notConnectedToInternet)
        let offline = try? await client.pollToken(base: instance, clientId: "c", deviceCode: "d", now: t0)
        XCTAssertEqual(offline, .pending)
    }

    func testRefreshAnswers() async {
        let transport = FakeNocturneTransport()
        let client = NocturneClient(transport: transport)
        transport.handler = { _ in (400, "{\"error\":\"invalid_grant\"}") }
        do {
            _ = try await client.refresh(base: instance, clientId: "c", refreshToken: "r", now: t0)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .signedOut)
        }
        // a proxy's plain-text refusal does not sign the person out
        transport.handler = { _ in (403, "Forbidden") }
        do {
            _ = try await client.refresh(base: instance, clientId: "c", refreshToken: "r", now: t0)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .http(403, "Forbidden"))
        }
        transport.handler = { _ in (200, "{\"access_token\":\"a2\"}") }
        let kept = try? await client.refresh(base: instance, clientId: "c", refreshToken: "r", now: t0)
        XCTAssertEqual(kept, NocturneTokens(accessToken: "a2", refreshToken: "r", expiresAt: t0))
        transport.handler = { _ in (200, "{}") }
        do {
            _ = try await client.refresh(base: instance, clientId: "c", refreshToken: "r", now: t0)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .invalid(NocturneTexts.text("failureNoToken", "Nocturne did not send a token.")))
        }
    }

    func testDeleteAnswers() async {
        let transport = FakeNocturneTransport()
        let client = NocturneClient(transport: transport)
        transport.handler = { _ in (404, "{}") }
        let missing = try? await client.deleteBySyncIdentifier(base: instance, endpoint: .bolus, syncIdentifier: "x", token: "t")
        XCTAssertEqual(missing, .notFound)
        transport.handler = { _ in (204, "") }
        let gone = try? await client.deleteById(base: instance, endpoint: .bgCheck, id: "srv", token: "t")
        XCTAssertEqual(gone, .deleted)
        transport.handler = { _ in (401, "") }
        do {
            _ = try await client.deleteById(base: instance, endpoint: .bgCheck, id: "srv", token: "t")
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .unauthorized)
        }
    }

    // MARK: Device flow

    private func authorization(expiresIn: Int = 300, interval: Int = 5) -> NocturneDeviceAuthorization {
        NocturneDeviceAuthorization(deviceCode: "dev-1", userCode: "ABCD-EFGH", verificationURI: instance + "/oauth/device",
                                    verificationURIComplete: nil, expiresIn: expiresIn, interval: interval)
    }

    /// Plays the answers in order, "pending" when they run out.
    private func pollTransport(_ answers: [(Int, String)]) -> FakeNocturneTransport {
        let transport = FakeNocturneTransport()
        var index = 0
        transport.handler = { _ in
            defer { index += 1 }
            return index < answers.count ? answers[index] : (400, "{\"error\":\"authorization_pending\"}")
        }
        return transport
    }

    private func waitForApproval(_ transport: FakeNocturneTransport, expiresIn: Int = 300, interval: Int = 5,
                                 sleeps: NocturneSleepLog) async throws -> NocturneTokens {
        let clock = NocturneTestClock(t0)
        return try await NocturneDeviceFlow.wait(client: NocturneClient(transport: transport), base: instance, clientId: "client-1",
                                                 authorization: authorization(expiresIn: expiresIn, interval: interval),
                                                 clock: { clock.now }, sleep: { seconds in
            sleeps.values.append(seconds)
            clock.now = clock.now.addingTimeInterval(seconds)
        })
    }

    func testDeviceFlowSlowsDownWhenAskedTo() async throws {
        let pending = (400, "{\"error\":\"authorization_pending\"}")
        let slow = (400, "{\"error\":\"slow_down\"}")
        let granted = (200, "{\"access_token\":\"acc\",\"refresh_token\":\"ref\",\"expires_in\":3600}")
        let sleeps = NocturneSleepLog()
        let tokens = try await waitForApproval(pollTransport([pending, slow, pending, granted]), sleeps: sleeps)
        XCTAssertEqual(tokens.accessToken, "acc")
        XCTAssertEqual(tokens.refreshToken, "ref")
        XCTAssertEqual(sleeps.values, [5, 5, 10, 10])
    }

    func testDeviceFlowTimesOut() async {
        let sleeps = NocturneSleepLog()
        do {
            _ = try await waitForApproval(pollTransport([]), expiresIn: 20, sleeps: sleeps)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .authorizationTimedOut)
        }
        XCTAssertEqual(sleeps.values, [5, 5, 5, 5])
    }

    func testDeviceFlowEndsWhenTheCodeExpiresOrIsDenied() async {
        let expiredSleeps = NocturneSleepLog()
        do {
            _ = try await waitForApproval(pollTransport([(400, "{\"error\":\"authorization_pending\"}"), (400, "{\"error\":\"expired_token\"}")]), sleeps: expiredSleeps)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .authorizationExpired)
        }
        XCTAssertEqual(expiredSleeps.values, [5, 5])
        let deniedSleeps = NocturneSleepLog()
        do {
            _ = try await waitForApproval(pollTransport([(400, "{\"error\":\"access_denied\"}")]), sleeps: deniedSleeps)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .authorizationDenied)
        }
        XCTAssertEqual(deniedSleeps.values, [5])
    }

    // MARK: Manager sign-in

    /// The server side of a sign-in: registration, the device code, one "pending" and then the tokens.
    private func signInHandler(clientIds: [String] = ["cid-1"], rejectFirstClient: Bool = false, tokenAnswer: (Int, String)? = nil)
        -> (URLRequest) -> (Int, String) {
        var registrations = 0
        var polls = 0
        return { request in
            let path = request.url?.path ?? ""
            let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            switch path {
            case "/api/oauth/register":
                defer { registrations += 1 }
                return (201, "{\"client_id\":\"" + clientIds[min(registrations, clientIds.count - 1)] + "\"}")
            case "/api/oauth/device":
                if rejectFirstClient && body.contains("client_id=cid-1") { return (400, "{\"error\":\"invalid_client\"}") }
                return (200, "{\"device_code\":\"dev-1\",\"user_code\":\"ABCD-EFGH\",\"verification_uri\":\"https://noc.example.com/oauth/device\","
                        + "\"verification_uri_complete\":\"https://noc.example.com/oauth/device?user_code=ABCD-EFGH\",\"expires_in\":300,\"interval\":5}")
            case "/api/oauth/token":
                defer { polls += 1 }
                if let answer = tokenAnswer { return answer }
                if polls == 0 { return (400, "{\"error\":\"authorization_pending\"}") }
                return (200, "{\"access_token\":\"acc-1\",\"refresh_token\":\"ref-1\",\"expires_in\":3600}")
            default:
                return (200, "{}")
            }
        }
    }

    private func manager(store: NocturneStore, transport: FakeNocturneTransport, sleeps: NocturneSleepLog) -> NocturneManager {
        let manager = NocturneManager(store: store, client: NocturneClient(transport: transport))
        manager.sleep = { seconds in sleeps.values.append(seconds) }
        return manager
    }

    func testSignInRegistersShowsTheCodeAndKeepsTheTokens() async throws {
        let store = makeStore()
        let transport = FakeNocturneTransport()
        transport.handler = signInHandler()
        let sleeps = NocturneSleepLog()
        var shown: NocturneDeviceAuthorization?
        try await manager(store: store, transport: transport, sleeps: sleeps).signIn(instance: "noc.example.com") { shown = $0 }

        XCTAssertEqual(shown?.userCode, "ABCD-EFGH")
        XCTAssertEqual(shown?.approvalURL?.absoluteString, "https://noc.example.com/oauth/device?user_code=ABCD-EFGH")
        XCTAssertEqual(sleeps.values, [5, 5])
        let session = store.session
        XCTAssertEqual(session?.accessToken, "acc-1")
        XCTAssertEqual(session?.refreshToken, "ref-1")
        XCTAssertEqual(session?.clientId, "cid-1")
        XCTAssertEqual(session?.instanceURL, instance)
        XCTAssertLessThan(abs((session?.accessExpiresAt.timeIntervalSinceNow ?? 0) - 3600), 10)
        XCTAssertEqual(store.registration, NocturneRegistration(instanceURL: instance, clientId: "cid-1"))
        XCTAssertEqual(store.settings.instanceURL, instance)
        XCTAssertEqual(store.state.owner, instance + "|cid-1")

        XCTAssertEqual(transport.requests.map { $0.url?.path ?? "" },
                       ["/api/oauth/register", "/api/oauth/device", "/api/oauth/token", "/api/oauth/token"])
        XCTAssertTrue(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Origin") == instance })
        XCTAssertEqual(transport.bodyString(transport.requests[1]), "client_id=cid-1&scope=glucose.readwrite%20treatments.readwrite%20devices.readwrite")
        XCTAssertEqual(transport.bodyString(transport.requests[2]),
                       "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&client_id=cid-1&device_code=dev-1")
    }

    func testSignInRegistersAgainWhenTheServerForgotTheClient() async throws {
        let store = makeStore()
        store.registration = NocturneRegistration(instanceURL: instance, clientId: "cid-1")
        let transport = FakeNocturneTransport()
        transport.handler = signInHandler(clientIds: ["cid-2"], rejectFirstClient: true)
        try await manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signIn(instance: instance) { _ in }
        XCTAssertEqual(store.session?.clientId, "cid-2")
        XCTAssertEqual(store.registration?.clientId, "cid-2")
        XCTAssertEqual(transport.requests(path: "/api/oauth/register").count, 1)
        XCTAssertEqual(transport.requests(path: "/api/oauth/device").count, 2)
    }

    func testSignInReusesTheClientIssuedBefore() async throws {
        let store = makeStore()
        store.registration = NocturneRegistration(instanceURL: instance, clientId: "cid-1")
        let transport = FakeNocturneTransport()
        transport.handler = signInHandler()
        try await manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signIn(instance: instance) { _ in }
        XCTAssertTrue(transport.requests(path: "/api/oauth/register").isEmpty)
        XCTAssertEqual(store.session?.clientId, "cid-1")
    }

    func testSignInWithAnAddressThatIsNoAddress() async {
        let store = makeStore()
        let transport = FakeNocturneTransport()
        do {
            try await manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signIn(instance: "ftp://example.com") { _ in }
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .invalid(NocturneTexts.text("failureInstance", "The Nocturne address is not valid.")))
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testADeniedSignInLeavesNoSession() async {
        let store = makeStore()
        let transport = FakeNocturneTransport()
        transport.handler = signInHandler(tokenAnswer: (400, "{\"error\":\"access_denied\"}"))
        do {
            try await manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signIn(instance: instance) { _ in }
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .authorizationDenied)
        }
        XCTAssertNil(store.session)
    }

    func testSigningInToAnotherInstanceRevokesTheOldOneFirst() async throws {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        store.updateState { $0.readingCursor = t0 }
        let transport = FakeNocturneTransport()
        transport.handler = signInHandler()
        try await manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signIn(instance: "https://other.example.com") { _ in }
        let first = transport.requests.first
        XCTAssertEqual(first?.url?.absoluteString, instance + "/api/oauth/revoke")
        XCTAssertEqual(transport.bodyString(first!), "token=refresh-1&token_type_hint=refresh_token")
        XCTAssertEqual(store.session?.instanceURL, "https://other.example.com")
        XCTAssertNil(store.state.readingCursor)
    }

    func testSignOutForgetsEverythingAndRevokesTheToken() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        store.registration = NocturneRegistration(instanceURL: instance, clientId: "client-1")
        let transport = FakeNocturneTransport()
        manager(store: store, transport: transport, sleeps: NocturneSleepLog()).signOut()
        XCTAssertNil(store.session)
        XCTAssertNil(store.registration)
        // the revocation runs in a task of its own
        for _ in 0..<100 where transport.requests(path: "/api/oauth/revoke").isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let revokes = transport.requests(path: "/api/oauth/revoke")
        XCTAssertEqual(revokes.count, 1)
        XCTAssertEqual(revokes.first.map { transport.bodyString($0) }, "token=refresh-1&token_type_hint=refresh_token")
    }

    func testSendAgainForgetsTheReadingCursor() {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        store.updateState { state in
            state.readingCursor = t0
            state.lastDeepSweepAt = t0
            state.calibrationCursor = t0
        }
        manager(store: store, transport: FakeNocturneTransport(), sleeps: NocturneSleepLog()).sendAgain()
        XCTAssertNil(store.state.readingCursor)
        XCTAssertNil(store.state.lastDeepSweepAt)
        // calibrations have no sync identifier at Nocturne: sending them again would double them
        XCTAssertEqual(store.state.calibrationCursor, t0)
    }

    // MARK: Token renewal

    private func authenticator(store: NocturneStore, transport: FakeNocturneTransport) -> NocturneAuthenticator {
        NocturneAuthenticator(store: store, client: NocturneClient(transport: transport), clock: { self.t0 })
    }

    func testAFreshTokenNeedsNoRequest() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        let transport = FakeNocturneTransport()
        let token = try? await authenticator(store: store, transport: transport).accessToken(forceRefresh: false)
        XCTAssertEqual(token, "access-1")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testATokenThatEndsWithinAMinuteIsRenewedAndTheRefreshTokenRotates() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(30))
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let token = try? await authenticator(store: store, transport: transport).accessToken(forceRefresh: false)
        XCTAssertEqual(token, "access-2")
        XCTAssertEqual(transport.bodyString(transport.requests[0]), "grant_type=refresh_token&client_id=client-1&refresh_token=refresh-1")
        XCTAssertEqual(store.session?.accessToken, "access-2")
        XCTAssertEqual(store.session?.refreshToken, "refresh-2")
        XCTAssertEqual(store.session?.accessExpiresAt, t0.addingTimeInterval(3600))
    }

    func testAForcedRenewalIgnoresAFreshToken() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let token = try? await authenticator(store: store, transport: transport).accessToken(forceRefresh: true)
        XCTAssertEqual(token, "access-2")
        XCTAssertEqual(transport.requests(path: "/api/oauth/token").count, 1)
    }

    func testARefusedRefreshTokenSignsTheSessionOut() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (400, "{\"error\":\"invalid_grant\"}") }
        do {
            _ = try await authenticator(store: store, transport: transport).accessToken(forceRefresh: false)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .signedOut)
        }
        XCTAssertNil(store.session)
    }

    func testATokenThatCannotBeRenewedEndsTheSessionOnlyWhenItHasEnded() async {
        let ended = makeStore(signedInUntil: t0.addingTimeInterval(-10), refreshToken: nil)
        do {
            _ = try await authenticator(store: ended, transport: FakeNocturneTransport()).accessToken(forceRefresh: false)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .signedOut)
        }
        XCTAssertNil(ended.session)
        let lasting = makeStore(signedInUntil: t0.addingTimeInterval(30), refreshToken: nil)
        let token = try? await authenticator(store: lasting, transport: FakeNocturneTransport()).accessToken(forceRefresh: false)
        XCTAssertEqual(token, "access-1")
        XCTAssertNotNil(lasting.session)
    }

    func testATransientRefreshFailureKeepsTheOldTokenWhileItLasts() async {
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (403, "Forbidden") }
        let lasting = makeStore(signedInUntil: t0.addingTimeInterval(30))
        let token = try? await authenticator(store: lasting, transport: transport).accessToken(forceRefresh: false)
        XCTAssertEqual(token, "access-1")
        XCTAssertNotNil(lasting.session)
        let ended = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        do {
            _ = try await authenticator(store: ended, transport: transport).accessToken(forceRefresh: false)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? NocturneFailure, .http(403, "Forbidden"))
        }
        XCTAssertNotNil(ended.session)
    }

    // MARK: Sync engine - readings

    func testNotSignedInSendsNothing() async {
        let store = makeStore()
        let transport = FakeNocturneTransport()
        let result = await engine(store: store, transport: transport, source: FakeNocturneSource(), clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .notSignedIn)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFirstRunSendsEveryReadingInBatches() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 1200, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()

        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.readings, 1200)
        XCTAssertEqual(result.treatments, 0)
        let uploads = transport.requests(path: "/api/v4/glucose/sensor/bulk", method: "POST")
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(uploads.map { FakeNocturneTransport.jsonArray($0).count }, [1000, 200])
        XCTAssertEqual(uploads[0].value(forHTTPHeaderField: "Authorization"), "Bearer access-1")
        XCTAssertEqual(uploads[0].value(forHTTPHeaderField: "Origin"), instance)
        let first = FakeNocturneTransport.jsonArray(uploads[0])[0]
        XCTAssertEqual(first["syncIdentifier"] as? String, "r0")
        XCTAssertEqual(first["dataSource"] as? String, "xdrip4ios")
        XCTAssertEqual(first["timestamp"] as? String, "2027-01-14T12:00:00.000Z")
        XCTAssertEqual(first["utcOffset"] as? Int, 60)
        XCTAssertEqual(first["direction"] as? String, "Flat")
        XCTAssertEqual(FakeNocturneTransport.jsonArray(uploads[1])[199]["timestamp"] as? String, "2027-01-15T07:59:00.000Z")

        let state = store.state
        XCTAssertEqual(state.owner, expectedOwner())
        XCTAssertEqual(state.readingCursor, t0)
        XCTAssertEqual(state.lastDeepSweepAt, t0)
        XCTAssertEqual(state.uploadedCount, 1200)
        XCTAssertEqual(state.lastSuccessAt, t0)
        XCTAssertEqual(state.lastAttemptAt, t0)
        XCTAssertNil(state.lastError)
    }

    func testLaterRunsLookBackTwentyMinutesAndOnceAnHourThreeHours() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(86_400))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        let clock = NocturneTestClock(t0)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()

        clock.now = t0.addingTimeInterval(120)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(source.readingQueries.count, 2)
        XCTAssertEqual(source.readingQueries[1].after, t0.addingTimeInterval(-1200))
        XCTAssertEqual(source.readingQueries[1].until, t0.addingTimeInterval(120))
        XCTAssertEqual(store.state.readingCursor, t0.addingTimeInterval(120))
        XCTAssertEqual(store.state.lastDeepSweepAt, t0)

        clock.now = t0.addingTimeInterval(7200)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(source.readingQueries[2].after, t0.addingTimeInterval(120 - 10_800))
        XCTAssertEqual(store.state.lastDeepSweepAt, t0.addingTimeInterval(7200))
    }

    func testNothingNewStillMovesTheCursorAndIsNotAnError() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let result = await engine(store: store, transport: transport, source: FakeNocturneSource(), clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .nothingNew)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(store.state.readingCursor, t0)
        XCTAssertEqual(store.state.lastSuccessAt, t0)
    }

    func testReadingsAreNotSentWhenTheirSwitchIsOff() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: false, treatments: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 5, endingAt: t0)
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertTrue(source.readingQueries.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertNil(store.state.readingCursor)
    }

    func testAnExpiredTokenIsRefreshedFirst() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 3, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.readings, 3)
        XCTAssertEqual(transport.requests.map { $0.url?.path ?? "" }, ["/api/oauth/token", "/api/v4/glucose/sensor/bulk"])
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer access-2")
        XCTAssertEqual(store.session?.refreshToken, "refresh-2")
    }

    func testA401IsAnsweredWithOneRefreshAndOneRetry() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        let normal = standardHandler()
        transport.handler = { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1" { return (401, "") }
            return normal(request)
        }
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 3, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.readings, 3)
        XCTAssertEqual(transport.requests.map { $0.url?.path ?? "" }, ["/api/v4/glucose/sensor/bulk", "/api/oauth/token", "/api/v4/glucose/sensor/bulk"])
        XCTAssertEqual(transport.requests[2].value(forHTTPHeaderField: "Authorization"), "Bearer access-2")
    }

    func testARefusedRefreshTokenEndsTheRunAndSignsOut() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        switches(store, readings: true, treatments: true)
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (400, "{\"error\":\"invalid_grant\"}") }
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 3, endingAt: t0)
        source.allTreatments = [treatment("xd-1", .bolus, value: 1)]
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .notSignedIn)
        XCTAssertNil(store.session)
        // the run stopped at the first call: the treatments were not tried
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(store.state.lastError, NocturneFailure.signedOut.message)
    }

    func testARecordNocturneRefusesIsFoundByHalvingAndSkipped() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true)
        let transport = FakeNocturneTransport()
        transport.handler = { request in
            let batch = FakeNocturneTransport.jsonArray(request)
            if batch.contains(where: { $0["syncIdentifier"] as? String == "r5" }) { return (400, "{\"title\":\"Bad Request\",\"detail\":\"mgdl is not valid\"}") }
            return (200, "[]")
        }
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 8, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()

        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.readings, 7)
        XCTAssertEqual(result.rejected, 1)
        XCTAssertEqual(transport.requests.map { FakeNocturneTransport.jsonArray($0).count }, [8, 4, 4, 2, 1, 1, 2])
        XCTAssertEqual(store.state.rejectedCount, 1)
        XCTAssertEqual(store.state.lastRejection, "mgdl is not valid")
        XCTAssertEqual(store.state.uploadedCount, 7)
        XCTAssertEqual(store.state.readingCursor, t0)
        XCTAssertNil(store.state.lastError)
    }

    func testAServerErrorKeepsTheCursorAndTheOtherStreamsGoOn() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true, treatments: true)
        let transport = FakeNocturneTransport()
        let normal = standardHandler()
        transport.handler = { request in
            request.url?.path == "/api/v4/glucose/sensor/bulk" ? (500, "oops") : normal(request)
        }
        let source = FakeNocturneSource()
        source.allReadings = readings(count: 3, endingAt: t0)
        source.allTreatments = [treatment("xd-1", .bolus, value: 1)]
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()

        XCTAssertEqual(result.outcome, .failed(NocturneFailure.http(500, "oops").message))
        XCTAssertEqual(result.readings, 0)
        XCTAssertEqual(result.treatments, 1)
        XCTAssertNil(store.state.readingCursor)
        XCTAssertEqual(store.state.lastError, NocturneFailure.http(500, "oops").message)
        XCTAssertNil(store.state.lastSuccessAt)
        XCTAssertNotNil(store.ledger["xd-1"])
    }

    func testAnotherInstanceStartsFromScratch() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: true)
        store.updateState { state in
            state.owner = "https://other.example.com|client-9"
            state.readingCursor = t0
            state.uploadedCount = 99
        }
        store.ledger = ["xd-1": NocturneLedgerEntry(kind: .bolus, fingerprint: "f", date: t0, serverId: nil)]
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(store.state.owner, expectedOwner())
        XCTAssertEqual(store.state.uploadedCount, 0)
        XCTAssertTrue(store.ledger.isEmpty)
        XCTAssertEqual(source.readingQueries.first?.after, t0.addingTimeInterval(-86_400))
    }

    // MARK: Sync engine - calibrations and phone status

    func testCalibrationsAreSentOnceAndTheCursorMoves() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(86_400))
        switches(store, calibrations: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        func calibration(_ id: String, _ seconds: Double, slope: Double) -> NocturneCalibrationSample {
            NocturneCalibrationSample(id: id, date: t0.addingTimeInterval(-seconds), slope: slope, intercept: -4.5, device: nil)
        }
        source.allCalibrations = [calibration("c1", 3000, slope: 0.95), calibration("c2", 2000, slope: 0), calibration("c3", 1000, slope: 1.05)]
        let clock = NocturneTestClock(t0)
        let first = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(first.calibrations, 2)
        let sent = FakeNocturneTransport.jsonArray(transport.requests(path: "/api/v4/glucose/calibrations/bulk")[0])
        XCTAssertEqual(sent.map { $0["slope"] as? Double }, [0.95, 1.05])
        XCTAssertEqual(store.state.calibrationCursor, t0.addingTimeInterval(-1000))

        clock.now = t0.addingTimeInterval(60)
        let second = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(second.calibrations, 0)
        XCTAssertEqual(transport.requests(path: "/api/v4/glucose/calibrations/bulk").count, 1)
        XCTAssertEqual(source.calibrationQueries[1].after, t0.addingTimeInterval(-1000))
    }

    func testPhoneStatusIsSentAtMostEveryFiveMinutes() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(86_400))
        switches(store, status: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        let clock = NocturneTestClock(t0)
        let first = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(first.statusSent, 1)
        let sent = FakeNocturneTransport.jsonArray(transport.requests(path: "/api/v4/device-status/uploader")[0])
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0]["type"] as? String, "phone")
        XCTAssertEqual(sent[0]["battery"] as? Int, 87)
        XCTAssertEqual(sent[0]["isCharging"] as? Bool, true)

        clock.now = t0.addingTimeInterval(120)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(transport.requests(path: "/api/v4/device-status/uploader").count, 1)
        clock.now = t0.addingTimeInterval(400)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(transport.requests(path: "/api/v4/device-status/uploader").count, 2)
    }

    // MARK: Sync engine - treatments

    func testTreatmentsGoToTheirCollections() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true, bgChecks: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler(bgCheckAnswer: "[{\"syncIdentifier\":\"xd-g\",\"id\":\"srv-1\"}]")
        let source = FakeNocturneSource()
        source.allTreatments = [
            treatment("xd-b", .bolus, value: 2.5, notes: "NovoRapid", minutesAgo: 60),
            treatment("xd-c", .carbs, value: 45, notes: "P:20 F:15", minutesAgo: 55),
            treatment("xd-g", .bgCheck, value: 104.4, minutesAgo: 50),
            treatment("xd-n", .note, notes: "Walked", minutesAgo: 40),
            treatment("xd-s", .sensorStart, minutesAgo: 30),
            treatment("xd-site", .siteChange, notes: "left arm", minutesAgo: 20)
        ]
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()

        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.treatments, 6)
        XCTAssertEqual(transport.requests.map { $0.url?.path ?? "" }, [
            "/api/v4/insulin/boluses/bulk", "/api/v4/nutrition/carbs/bulk", "/api/v4/observations/bg-checks/bulk",
            "/api/v4/observations/notes/bulk", "/api/v4/observations/device-events/bulk"
        ])
        XCTAssertEqual(transport.requests.map { FakeNocturneTransport.jsonArray($0).count }, [1, 1, 1, 1, 2])
        let bolus = FakeNocturneTransport.jsonArray(transport.requests[0])[0]
        XCTAssertEqual(bolus["insulin"] as? Double, 2.5)
        XCTAssertEqual(bolus["insulinType"] as? String, "NovoRapid")
        // t0 = 1_800_000_000 = 2027-01-15T08:00:00Z, the bolus is 60 minutes older
        XCTAssertEqual(bolus["timestamp"] as? String, "2027-01-15T07:00:00.000Z")
        let events = FakeNocturneTransport.jsonArray(transport.requests[4])
        XCTAssertEqual(events.map { $0["eventType"] as? String }, ["SensorStart", "SiteChange"])

        let ledger = store.ledger
        XCTAssertEqual(Set(ledger.keys), ["xd-b", "xd-c", "xd-g", "xd-n", "xd-s", "xd-site"])
        XCTAssertEqual(ledger["xd-b"]?.kind, .bolus)
        XCTAssertEqual(ledger["xd-b"]?.date, t0.addingTimeInterval(-3600))
        XCTAssertEqual(ledger["xd-b"]?.fingerprint.count, 64)
        XCTAssertEqual(ledger["xd-g"]?.serverId, "srv-1")
        XCTAssertNil(ledger["xd-b"]?.serverId)
        XCTAssertEqual(store.state.uploadedCount, 6)
    }

    func testTreatmentsAlreadySentAreNotSentAgainUntilTheyChange() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(86_400))
        switches(store, treatments: true)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allTreatments = [treatment("xd-b", .bolus, value: 2.5)]
        let clock = NocturneTestClock(t0)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(transport.requests.count, 1)

        clock.now = t0.addingTimeInterval(120)
        let again = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(again.outcome, .nothingNew)
        XCTAssertEqual(transport.requests.count, 1)

        source.allTreatments = [treatment("xd-b", .bolus, value: 3)]
        clock.now = t0.addingTimeInterval(240)
        let edited = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(edited.treatments, 1)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(FakeNocturneTransport.jsonArray(transport.requests[1])[0]["insulin"] as? Double, 3)
        XCTAssertEqual(FakeNocturneTransport.jsonArray(transport.requests[1])[0]["syncIdentifier"] as? String, "xd-b")
    }

    func testADeletedTreatmentIsDeletedAtNocturne() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true, bgChecks: true)
        func entry(_ kind: NocturneTreatmentKind, serverId: String? = nil) -> NocturneLedgerEntry {
            NocturneLedgerEntry(kind: kind, fingerprint: "f", date: t0.addingTimeInterval(-3600), serverId: serverId)
        }
        seedLedger([
            "xd-bolus": entry(.bolus), "xd-note": entry(.note), "xd-check": entry(.bgCheck, serverId: "srv-9"),
            "xd-check-unknown": entry(.bgCheck), "xd-old": NocturneLedgerEntry(kind: .bolus, fingerprint: "f", date: t0.addingTimeInterval(-20 * 86_400), serverId: nil)
        ], in: store)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()

        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.deleted, 3)
        let deletes = transport.requests.filter { $0.httpMethod == "DELETE" }
        XCTAssertEqual(Set(deletes.map { ($0.url?.path ?? "") + "?" + ($0.url?.query ?? "") }), [
            "/api/v4/insulin/boluses/by-sync-id?dataSource=xdrip4ios&syncIdentifier=xd-bolus",
            "/api/v4/observations/notes/by-sync-id?dataSource=xdrip4ios&syncIdentifier=xd-note",
            "/api/v4/observations/bg-checks/srv-9?"
        ])
        // a BG check whose server id is unknown cannot be deleted; an entry older than the window is forgotten
        XCTAssertTrue(store.ledger.isEmpty)
        XCTAssertEqual(store.state.deletedCount, 3)
    }

    func testARecordThatIsAlreadyGoneIsNotAnError() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true)
        seedLedger(["xd-bolus": NocturneLedgerEntry(kind: .bolus, fingerprint: "f", date: t0.addingTimeInterval(-3600), serverId: nil)], in: store)
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (404, "{}") }
        let result = await engine(store: store, transport: transport, source: FakeNocturneSource(), clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .nothingNew)
        XCTAssertEqual(result.deleted, 0)
        XCTAssertTrue(store.ledger.isEmpty)
        XCTAssertNil(store.state.lastError)
    }

    func testSwitchingAKindOffNeverDeletesAnything() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true, bgChecks: false)
        seedLedger(["xd-check": NocturneLedgerEntry(kind: .bgCheck, fingerprint: "f", date: t0.addingTimeInterval(-3600), serverId: "srv-9")], in: store)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allTreatments = [treatment("xd-check", .bgCheck, value: 100)]
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.outcome, .nothingNew)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertNotNil(store.ledger["xd-check"])
    }

    func testATreatmentThatChangedKindIsDeletedAndSentAsTheNewKind() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true)
        seedLedger(["xd-1": NocturneLedgerEntry(kind: .bolus, fingerprint: "f", date: t0.addingTimeInterval(-600), serverId: nil)], in: store)
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        let source = FakeNocturneSource()
        source.allTreatments = [treatment("xd-1", .carbs, value: 20)]
        let result = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(result.deleted, 1)
        XCTAssertEqual(result.treatments, 1)
        XCTAssertEqual(transport.requests.map { ($0.httpMethod ?? "") + " " + ($0.url?.path ?? "") },
                       ["DELETE /api/v4/insulin/boluses/by-sync-id", "POST /api/v4/nutrition/carbs/bulk"])
        XCTAssertEqual(store.ledger["xd-1"]?.kind, .carbs)
    }

    func testATreatmentNocturneRefusesIsSkippedAndNotSentAgain() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(86_400))
        switches(store, treatments: true)
        let transport = FakeNocturneTransport()
        transport.handler = { _ in (400, "{\"detail\":\"insulin is too large\"}") }
        let source = FakeNocturneSource()
        source.allTreatments = [treatment("xd-1", .bolus, value: 500)]
        let clock = NocturneTestClock(t0)
        let first = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(first.rejected, 1)
        XCTAssertEqual(first.treatments, 0)
        XCTAssertEqual(store.state.lastRejection, "insulin is too large")
        XCTAssertNotNil(store.ledger["xd-1"])

        clock.now = t0.addingTimeInterval(120)
        _ = await engine(store: store, transport: transport, source: source, clock: clock).run()
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testTreatmentsWithTheirSwitchOffAreNotRead() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, readings: false, treatments: false, bgChecks: false)
        let transport = FakeNocturneTransport()
        let source = FakeNocturneSource()
        source.allTreatments = [treatment("xd-1", .bolus, value: 1)]
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertTrue(source.treatmentQueries.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
        // only BG checks: the treatments are read, a bolus is not sent
        switches(store, treatments: false, bgChecks: true)
        transport.handler = standardHandler()
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(source.treatmentQueries.count, 1)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testTreatmentsAreComparedOverTheLongerOfTwoWeeksAndTheBackfillPeriod() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        switches(store, treatments: true, backfillDays: 30)
        let source = FakeNocturneSource()
        let transport = FakeNocturneTransport()
        transport.handler = standardHandler()
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(source.treatmentQueries, [t0.addingTimeInterval(-30 * 86_400)])
        switches(store, treatments: true, backfillDays: 3)
        _ = await engine(store: store, transport: transport, source: source, clock: NocturneTestClock(t0)).run()
        XCTAssertEqual(source.treatmentQueries.last, t0.addingTimeInterval(-14 * 86_400))
    }
}
