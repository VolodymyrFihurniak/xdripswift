//
//  TidepoolTests.swift
//  xdripTests
//
//  Tidepool upload: sign-in maths, time formats, datums, batches, windows, requests, answers and the sync
//  engine over a fake transport and a fake data source. Expected values of the pure helpers come from a Python
//  port of the same logic (scratchpad tidepool_port.py, hashlib / urllib / zoneinfo), not from reading the code.
//

import XCTest
@testable import xdrip

/// Answers every request with `handler` and keeps the requests.
private final class FakeTidepoolTransport: TidepoolTransport {
    var handler: (URLRequest) -> (Int, String) = { _ in (200, "{}") }
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        requests.append(request)
        let answer = handler(request)
        return (statusCode: answer.0, body: Data(answer.1.utf8))
    }

    func requests(path: String, method: String) -> [URLRequest] {
        requests.filter { $0.url?.path == path && $0.httpMethod == method }
    }

    func dataRequests() -> [URLRequest] {
        requests.filter { ($0.url?.path ?? "").hasSuffix("/data") && $0.httpMethod == "POST" }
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

@MainActor private final class FakeTidepoolSource: TidepoolDataSource {
    var allReadings: [TidepoolReadingSample] = []
    var allTreatments: [TidepoolTreatmentSample] = []
    private(set) var readingQueries: [(after: Date, until: Date)] = []
    private(set) var treatmentQueries: [(after: Date, until: Date)] = []

    func readings(after: Date, until: Date) -> [TidepoolReadingSample] {
        readingQueries.append((after, until))
        return allReadings.filter { $0.date > after && $0.date <= until }
    }

    func treatments(after: Date, until: Date) -> [TidepoolTreatmentSample] {
        treatmentQueries.append((after, until))
        return allTreatments.filter { $0.date > after && $0.date <= until }
    }
}

private final class TestClock {
    var now: Date

    init(_ now: Date) { self.now = now }
}

@MainActor final class TidepoolTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let clientInfo = TidepoolClientInfo(name: "org.test.app", version: "1.2.3")
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "TidepoolTests")!
        defaults.removePersistentDomain(forName: "TidepoolTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "TidepoolTests")
    }

    // MARK: Helpers

    private func session(expiresAt: Date, userId: String = "user-1") -> TidepoolSession {
        TidepoolSession(accessToken: "access-1", refreshToken: "refresh-1", accessExpiresAt: expiresAt, userId: userId,
                        email: "me@example.com", environment: .production, clientId: "xdrip")
    }

    private func makeStore(signedInUntil expiry: Date? = nil) -> TidepoolStore {
        let store = TidepoolStore(defaults: defaults, sessionStore: TidepoolMemorySessionStore())
        if let expiry = expiry { store.saveSession(session(expiresAt: expiry)) }
        return store
    }

    private func standardHandler(datasetId: String = "upid_new", existing: String? = nil) -> (URLRequest) -> (Int, String) {
        return { request in
            let path = request.url?.path ?? ""
            let method = request.httpMethod ?? ""
            if method == "GET" && path == "/v1/users/user-1/data_sets" {
                if let existing = existing {
                    return (200, "[{\"dataSetType\":\"continuous\",\"uploadId\":\"" + existing + "\"}]")
                }
                return (200, "[]")
            }
            if method == "POST" && path == "/v1/users/user-1/data_sets" {
                return (200, "{\"data\":{\"uploadId\":\"" + datasetId + "\"}}")
            }
            if path == "/realms/tidepool/protocol/openid-connect/token" {
                return (200, "{\"access_token\":\"access-2\",\"refresh_token\":\"refresh-2\",\"expires_in\":300}")
            }
            if path.hasSuffix("/data") {
                return (200, "{\"data\":[]}")
            }
            return (404, "{}")
        }
    }

    private func engine(store: TidepoolStore, transport: FakeTidepoolTransport, source: FakeTidepoolSource, clock: TestClock) -> TidepoolSyncEngine {
        TidepoolSyncEngine(store: store, client: TidepoolClient(transport: transport), source: source, clientInfo: clientInfo,
                           timeZone: { TimeZone(secondsFromGMT: 3600)! }, clock: { clock.now })
    }

    private func readings(count: Int, endingAt end: Date, idPrefix: String = "r") -> [TidepoolReadingSample] {
        var result: [TidepoolReadingSample] = []
        for index in 0..<count {
            let date = end.addingTimeInterval(-Double(count - index) * 60)
            result.append(TidepoolReadingSample(id: idPrefix + String(index), date: date, mgdl: 100 + Double(index % 50)))
        }
        return result
    }

    private func oneDay(_ store: TidepoolStore) {
        var settings = store.settings
        settings.backfillDays = 1
        store.settings = settings
    }

    private func expectedOwner() -> String { "production|user-1|org.test.app" }

    // MARK: Sign-in maths

    func testPKCEChallengeMatchesTheRFC7636Vector() {
        XCTAssertEqual(TidepoolPKCE.challenge(forVerifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testRandomTokensAreURLSafeAndLongEnough() {
        let verifier = TidepoolPKCE.randomToken(byteCount: 64)
        let state = TidepoolPKCE.randomToken(byteCount: 16)
        XCTAssertEqual(verifier.count, 86)
        XCTAssertEqual(state.count, 22)
        XCTAssertNotEqual(verifier, TidepoolPKCE.randomToken(byteCount: 64))
        XCTAssertNil(verifier.rangeOfCharacter(from: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_").inverted))
    }

    func testAuthorizationURLs() {
        let production = TidepoolAuthorization.url(environment: .production, clientId: "xdrip", redirectURI: "xdrip://callback/tidepool",
                                                   state: "st4te", challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
                                                   loginHint: nil, forceLogin: false)
        XCTAssertEqual(production?.absoluteString,
                       "https://auth.tidepool.org/realms/tidepool/protocol/openid-connect/auth?response_type=code&client_id=xdrip&redirect_uri=xdrip%3A%2F%2Fcallback%2Ftidepool&scope=openid%20offline_access&state=st4te&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256")
        let integration = TidepoolAuthorization.url(environment: .integration, clientId: "xdrip", redirectURI: "xdrip://callback/tidepool",
                                                    state: "st4te", challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
                                                    loginHint: "me@example.com", forceLogin: true)
        XCTAssertEqual(integration?.absoluteString,
                       "https://auth.integration.tidepool.org/realms/integration/protocol/openid-connect/auth?response_type=code&client_id=xdrip&redirect_uri=xdrip%3A%2F%2Fcallback%2Ftidepool&scope=openid%20offline_access&state=st4te&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256&login_hint=me%40example.com&prompt=login")
    }

    func testCodeExchangeRequest() {
        let request = TidepoolRequests.codeExchange(environment: .production, clientId: "xdrip", redirectURI: "xdrip://callback/tidepool",
                                                    code: "a b/c+d", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://auth.tidepool.org/realms/tidepool/protocol/openid-connect/token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(String(data: request.httpBody ?? Data(), encoding: .utf8),
                       "grant_type=authorization_code&client_id=xdrip&code=a%20b%2Fc%2Bd&redirect_uri=xdrip%3A%2F%2Fcallback%2Ftidepool&code_verifier=dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
    }

    func testCallbackParsing() {
        let good = URL(string: "xdrip://callback/tidepool?code=abc123&state=st4te&session_state=zz")!
        XCTAssertEqual(TidepoolCallback.parse(good, expectedState: "st4te"), .code("abc123"))
        let wrongState = URL(string: "xdrip://callback/tidepool?code=abc123&state=other")!
        XCTAssertEqual(TidepoolCallback.parse(wrongState, expectedState: "st4te"),
                       .error(TidepoolTexts.text("failureState", "The sign-in answer did not match the request.")))
        let refused = URL(string: "xdrip://callback/tidepool?error=access_denied&error_description=User%20cancelled&state=st4te")!
        XCTAssertEqual(TidepoolCallback.parse(refused, expectedState: "st4te"), .error("User cancelled"))
        let noCode = URL(string: "xdrip://callback/tidepool?state=st4te")!
        XCTAssertEqual(TidepoolCallback.parse(noCode, expectedState: "st4te"),
                       .error(TidepoolTexts.text("failureNoCode", "Tidepool did not send a sign-in code.")))
    }

    func testTokenParsing() {
        let body = Data("{\"access_token\":\"a1\",\"refresh_token\":\"r1\",\"expires_in\":300,\"refresh_expires_in\":0}".utf8)
        XCTAssertEqual(TidepoolTokenParser.tokens(from: body, now: t0, fallbackRefreshToken: "old"),
                       TidepoolTokens(accessToken: "a1", refreshToken: "r1", expiresAt: t0.addingTimeInterval(300)))
        let withoutRefresh = Data("{\"access_token\":\"a2\",\"expires_in\":60}".utf8)
        XCTAssertEqual(TidepoolTokenParser.tokens(from: withoutRefresh, now: t0, fallbackRefreshToken: "old")?.refreshToken, "old")
        XCTAssertNil(TidepoolTokenParser.tokens(from: Data("{\"expires_in\":60}".utf8), now: t0, fallbackRefreshToken: nil))
        XCTAssertNil(TidepoolTokenParser.tokens(from: Data("nope".utf8), now: t0, fallbackRefreshToken: nil))
        XCTAssertEqual(TidepoolTokenParser.errorCode(from: Data("{\"error\":\"invalid_grant\"}".utf8)), "invalid_grant")
    }

    func testTheUserIdIsReadFromTheTokenWhenUserInfoFails() {
        // payload {"sub":"user-abc-123","email":"a@b.c"}
        XCTAssertEqual(TidepoolJWT.subject("eyJhbGciOiJub25lIn0.eyJzdWIiOiJ1c2VyLWFiYy0xMjMiLCJlbWFpbCI6ImFAYi5jIn0.sig"), "user-abc-123")
        // payload {"email":"a@b.c"}
        XCTAssertNil(TidepoolJWT.subject("eyJhbGciOiJub25lIn0.eyJlbWFpbCI6ImFAYi5jIn0.sig"))
        XCTAssertNil(TidepoolJWT.subject("abc"))
    }

    // MARK: Time, ids, version

    func testTimeFormats() {
        let berlin = TidepoolTimeFormatter(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let winter = Date(timeIntervalSince1970: 1_700_000_000.5)
        XCTAssertEqual(berlin.utc(winter), "2023-11-14T22:13:20.500Z")
        XCTAssertEqual(berlin.local(winter), "2023-11-14T23:13:20")
        XCTAssertEqual(berlin.offsetMinutes(winter), 60)
        let summer = Date(timeIntervalSince1970: 1_720_000_000.25)
        XCTAssertEqual(berlin.utc(summer), "2024-07-03T09:46:40.250Z")
        XCTAssertEqual(berlin.local(summer), "2024-07-03T11:46:40")
        XCTAssertEqual(berlin.offsetMinutes(summer), 120)
        let newYork = TidepoolTimeFormatter(timeZone: TimeZone(identifier: "America/New_York")!)
        let whole = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(newYork.utc(whole), "2023-11-14T22:13:20.000Z")
        XCTAssertEqual(newYork.local(whole), "2023-11-14T17:13:20")
        XCTAssertEqual(newYork.offsetMinutes(whole), -300)
    }

    func testTreatmentOriginIdIsAHashOfTheStoreAddress() {
        let uri = "x-coredata://11111111-2222-3333-4444-555555555555/TreatmentEntry/p42"
        XCTAssertEqual(TidepoolOrigin.treatmentId(objectURI: uri), "xdrip-0c0f91d0ef1ab97b0d8291ab3e008cb2")
        XCTAssertNotEqual(TidepoolOrigin.treatmentId(objectURI: uri + "1"), TidepoolOrigin.treatmentId(objectURI: uri))
    }

    func testSemanticVersion() {
        XCTAssertEqual(TidepoolVersion.semantic("7.2.1"), "7.2.1")
        XCTAssertEqual(TidepoolVersion.semantic("7.2"), "7.2.0")
        XCTAssertEqual(TidepoolVersion.semantic("10"), "10.0.0")
        XCTAssertEqual(TidepoolVersion.semantic("7.2.1.3"), "7.2.1")
        XCTAssertEqual(TidepoolVersion.semantic("abc"), "0.1.0")
        XCTAssertEqual(TidepoolVersion.semantic(""), "0.1.0")
        XCTAssertEqual(TidepoolVersion.semantic("v7.2"), "0.1.0")
        XCTAssertEqual(TidepoolVersion.semantic(nil), "0.1.0")
    }

    // MARK: Datums

    private func builder() -> TidepoolDatumBuilder {
        TidepoolDatumBuilder(timeZone: TimeZone(identifier: "Europe/Berlin")!, deviceId: "xDrip4iOS-abcd1234")
    }

    private func assertPayload(_ datum: TidepoolDatum?, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard let datum = datum else { return XCTFail("no datum", file: file, line: line) }
        XCTAssertEqual(NSDictionary(dictionary: datum.payload), NSDictionary(dictionary: expected), file: file, line: line)
    }

    func testSensorGlucoseDatum() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.5)
        assertPayload(builder().cbg(TidepoolReadingSample(id: "rid1", date: date, mgdl: 123.6)), [
            "type": "cbg", "time": "2023-11-14T22:13:20.500Z", "deviceTime": "2023-11-14T23:13:20", "timezoneOffset": 60,
            "deviceId": "xDrip4iOS-abcd1234", "origin": ["id": "rid1"], "units": "mg/dL", "value": 124
        ])
        assertPayload(builder().cbg(TidepoolReadingSample(id: "", date: date, mgdl: 123.4)), [
            "type": "cbg", "time": "2023-11-14T22:13:20.500Z", "deviceTime": "2023-11-14T23:13:20", "timezoneOffset": 60,
            "deviceId": "xDrip4iOS-abcd1234", "origin": ["id": "xdrip-cbg-1700000000500"], "units": "mg/dL", "value": 123
        ])
    }

    func testTreatmentDatums() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.5)
        assertPayload(builder().treatment(TidepoolTreatmentSample(id: "t1", date: date, kind: .bgCheck, value: 98.4)), [
            "type": "smbg", "subType": "manual", "time": "2023-11-14T22:13:20.500Z", "deviceTime": "2023-11-14T23:13:20", "timezoneOffset": 60,
            "deviceId": "xDrip4iOS-abcd1234", "origin": ["id": "t1"], "units": "mg/dL", "value": 98
        ])
        assertPayload(builder().treatment(TidepoolTreatmentSample(id: "t2", date: date, kind: .insulin, value: 4.5)), [
            "type": "bolus", "subType": "normal", "time": "2023-11-14T22:13:20.500Z", "deviceTime": "2023-11-14T23:13:20", "timezoneOffset": 60,
            "deviceId": "xDrip4iOS-abcd1234", "origin": ["id": "t2"], "normal": 4.5
        ])
        assertPayload(builder().treatment(TidepoolTreatmentSample(id: "t3", date: date, kind: .carbs, value: 45)), [
            "type": "food", "time": "2023-11-14T22:13:20.500Z", "deviceTime": "2023-11-14T23:13:20", "timezoneOffset": 60,
            "deviceId": "xDrip4iOS-abcd1234", "origin": ["id": "t3"], "nutrition": ["carbohydrate": ["net": 45.0, "units": "grams"]]
        ])
    }

    func testValuesTidepoolWouldRefuseAreLeftOut() {
        let date = t0
        XCTAssertNil(builder().cbg(TidepoolReadingSample(id: "a", date: date, mgdl: 10)))
        XCTAssertNil(builder().cbg(TidepoolReadingSample(id: "a", date: date, mgdl: 700)))
        XCTAssertNil(builder().cbg(TidepoolReadingSample(id: "a", date: date, mgdl: Double.nan)))
        XCTAssertNotNil(builder().cbg(TidepoolReadingSample(id: "a", date: date, mgdl: 20)))
        XCTAssertNotNil(builder().cbg(TidepoolReadingSample(id: "a", date: date, mgdl: 600)))
        XCTAssertNil(builder().treatment(TidepoolTreatmentSample(id: "b", date: date, kind: .insulin, value: 0)))
        XCTAssertNil(builder().treatment(TidepoolTreatmentSample(id: "b", date: date, kind: .insulin, value: 150)))
        XCTAssertNil(builder().treatment(TidepoolTreatmentSample(id: "b", date: date, kind: .carbs, value: 1500)))
        XCTAssertNil(builder().treatment(TidepoolTreatmentSample(id: "b", date: date, kind: .bgCheck, value: 10)))
        XCTAssertNil(builder().treatment(TidepoolTreatmentSample(id: "", date: date, kind: .carbs, value: 30)))
    }

    func testDatumsAreSortedByTimeThenKind() {
        let early = t0.addingTimeInterval(-60)
        let readings = [TidepoolReadingSample(id: "r2", date: t0, mgdl: 100), TidepoolReadingSample(id: "r1", date: early, mgdl: 90),
                        TidepoolReadingSample(id: "bad", date: t0, mgdl: 5)]
        let treatments = [TidepoolTreatmentSample(id: "food", date: t0, kind: .carbs, value: 20),
                          TidepoolTreatmentSample(id: "bolus", date: t0, kind: .insulin, value: 2),
                          TidepoolTreatmentSample(id: "check", date: t0, kind: .bgCheck, value: 110)]
        let built = builder().datums(readings: readings, treatments: treatments)
        XCTAssertEqual(built.skipped, 1)
        XCTAssertEqual(built.datums.map { $0.payload["type"] as? String ?? "" }, ["cbg", "cbg", "smbg", "bolus", "food"])
        XCTAssertEqual((built.datums[0].payload["origin"] as? [String: String])?["id"], "r1")
    }

    func testBatchesHoldAtMostTheLimit() {
        func datums(_ count: Int) -> [TidepoolDatum] {
            Array(repeating: TidepoolDatum(kind: .reading, date: Date(timeIntervalSince1970: 0), rank: 0, payload: [:]), count: count)
        }
        XCTAssertEqual(TidepoolBatcher.batches(datums(2500)).map { $0.count }, [1000, 1000, 500])
        XCTAssertEqual(TidepoolBatcher.batches(datums(1000)).map { $0.count }, [1000])
        XCTAssertEqual(TidepoolBatcher.batches(datums(7), limit: 3).map { $0.count }, [3, 3, 1])
        XCTAssertTrue(TidepoolBatcher.batches([]).isEmpty)
    }

    // MARK: Windows

    func testWindowStart() {
        XCTAssertEqual(TidepoolWindow.start(cursor: nil, now: t0, backfillDays: 14).timeIntervalSince1970, 1_798_790_400)
        XCTAssertEqual(TidepoolWindow.start(cursor: t0.addingTimeInterval(-1000), now: t0, backfillDays: 14).timeIntervalSince1970, 1_799_988_200)
        // a cursor older than 60 days is held at 60 days, a backfill is too
        XCTAssertEqual(TidepoolWindow.start(cursor: t0.addingTimeInterval(-90 * 86_400), now: t0, backfillDays: 14).timeIntervalSince1970, 1_794_816_000)
        XCTAssertEqual(TidepoolWindow.start(cursor: nil, now: t0, backfillDays: 90).timeIntervalSince1970, 1_794_816_000)
        // a cursor in the future (the clock was set back) counts as now
        XCTAssertEqual(TidepoolWindow.start(cursor: t0.addingTimeInterval(500), now: t0, backfillDays: 14).timeIntervalSince1970, 1_799_989_200)
    }

    func testWindowChunks() {
        let chunks = TidepoolWindow.chunks(start: t0.addingTimeInterval(-2.5 * 86_400), end: t0)
        XCTAssertEqual(chunks.map { $0.from.timeIntervalSince1970 }, [1_799_784_000, 1_799_870_400, 1_799_956_800])
        XCTAssertEqual(chunks.map { $0.to.timeIntervalSince1970 }, [1_799_870_400, 1_799_956_800, 1_800_000_000])
        XCTAssertTrue(TidepoolWindow.chunks(start: t0, end: t0).isEmpty)
    }

    // MARK: Requests and answers

    func testPlatformRequestsCarryTheSessionAndClientHeaders() {
        let upload = TidepoolRequests.api(environment: .production, method: "POST", path: TidepoolRequests.uploadPath(datasetId: "upid_abc"),
                                          token: "tok", clientInfo: clientInfo, body: Data("[]".utf8))
        XCTAssertEqual(upload?.url?.absoluteString, "https://api.tidepool.org/v1/datasets/upid_abc/data")
        XCTAssertEqual(upload?.value(forHTTPHeaderField: "X-Tidepool-Session-Token"), "tok")
        XCTAssertEqual(upload?.value(forHTTPHeaderField: "X-Tidepool-Client-Name"), "org.test.app")
        XCTAssertEqual(upload?.value(forHTTPHeaderField: "X-Tidepool-Client-Version"), "1.2.3")
        XCTAssertEqual(upload?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let list = TidepoolRequests.api(environment: .integration, method: "GET", path: TidepoolRequests.listDatasetsPath(userId: "user-1"),
                                        query: [("client.name", "org.test.app"), ("size", "10")], token: "tok", clientInfo: clientInfo)
        XCTAssertEqual(list?.url?.absoluteString, "https://int-api.tidepool.org/v1/users/user-1/data_sets?client.name=org.test.app&size=10")
        XCTAssertNil(list?.value(forHTTPHeaderField: "Content-Type"))
    }

    func testDatasetBody() {
        let formatter = TidepoolTimeFormatter(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let body = TidepoolEncoding.datasetBody(clientInfo: clientInfo, deviceId: "xDrip4iOS-abcd1234", formatter: formatter,
                                                now: Date(timeIntervalSince1970: 1_700_000_000.5))
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "upload")
        XCTAssertEqual(object?["dataSetType"] as? String, "continuous")
        XCTAssertEqual((object?["client"] as? [String: String]) ?? [:], ["name": "org.test.app", "version": "1.2.3"])
        XCTAssertEqual((object?["deduplicator"] as? [String: String]) ?? [:], ["name": "org.tidepool.deduplicator.dataset.delete.origin"])
        XCTAssertEqual(object?["deviceTags"] as? [String], ["bgm", "cgm", "insulin-pump"])
        XCTAssertEqual(object?["deviceId"] as? String, "xDrip4iOS-abcd1234")
        XCTAssertEqual(object?["time"] as? String, "2023-11-14T22:13:20.500Z")
        XCTAssertEqual(object?["computerTime"] as? String, "2023-11-14T23:13:20")
        XCTAssertEqual(object?["timezone"] as? String, "Europe/Berlin")
        XCTAssertEqual(object?["timezoneOffset"] as? Int, 60)
        XCTAssertEqual(object?["timeProcessing"] as? String, "none")
        XCTAssertEqual(object?["version"] as? String, "1.2.3")
    }

    func testDatasetAnswers() {
        XCTAssertEqual(TidepoolResponseParser.createdDatasetId(from: Data("{\"data\":{\"uploadId\":\"upid_1\",\"id\":\"x\"}}".utf8)), "upid_1")
        XCTAssertEqual(TidepoolResponseParser.createdDatasetId(from: Data("{\"id\":\"abc\"}".utf8)), "abc")
        XCTAssertEqual(TidepoolResponseParser.createdDatasetId(from: Data("{\"uploadId\":\"u2\"}".utf8)), "u2")
        XCTAssertNil(TidepoolResponseParser.createdDatasetId(from: Data("[]".utf8)))
        XCTAssertNil(TidepoolResponseParser.createdDatasetId(from: Data("nope".utf8)))

        let plain = "[{\"dataSetType\":\"normal\",\"uploadId\":\"n1\"},{\"dataSetType\":\"continuous\",\"uploadId\":\"c1\"}]"
        XCTAssertEqual(TidepoolResponseParser.openContinuousDatasetId(from: Data(plain.utf8)), "c1")
        let wrapped = "{\"data\":[{\"dataSetType\":\"continuous\",\"dataState\":\"closed\",\"uploadId\":\"c0\"},{\"data\":{\"dataSetType\":\"continuous\",\"uploadId\":\"c2\"}}]}"
        XCTAssertEqual(TidepoolResponseParser.openContinuousDatasetId(from: Data(wrapped.utf8)), "c2")
        XCTAssertNil(TidepoolResponseParser.openContinuousDatasetId(from: Data("[]".utf8)))
    }

    func testErrorText() {
        let detail = "{\"errors\":[{\"code\":\"value-out-of-range\",\"detail\":\"Value out of range\",\"source\":{\"pointer\":\"/3/value\"}}]}"
        XCTAssertEqual(TidepoolResponseParser.errorText(from: Data(detail.utf8), status: 400), "Value out of range (/3/value)")
        XCTAssertEqual(TidepoolResponseParser.errorText(from: Data("{\"code\":400,\"reason\":\"Missing\"}".utf8), status: 400), "Missing")
        XCTAssertEqual(TidepoolResponseParser.errorText(from: Data("not json".utf8), status: 502), HTTPURLResponse.localizedString(forStatusCode: 502))
        let long = "{\"detail\":\"" + String(repeating: "x", count: 500) + "\"}"
        XCTAssertEqual(TidepoolResponseParser.errorText(from: Data(long.utf8), status: 400).count, 200)
    }

    // MARK: Store

    func testSettingsDefaultsAndRoundTrip() {
        let store = makeStore()
        XCTAssertEqual(store.settings, TidepoolSettings())
        XCTAssertFalse(store.settings.enabled)
        XCTAssertTrue(store.settings.uploadTreatments)
        XCTAssertEqual(store.settings.environment, .production)
        XCTAssertEqual(store.settings.backfillDays, 14)
        XCTAssertEqual(store.settings.effectiveClientId, "xdrip")
        XCTAssertEqual(store.settings.effectiveRedirectURI, "xdrip://callback/tidepool")
        XCTAssertEqual(store.settings.callbackScheme, "xdrip")

        var changed = TidepoolSettings()
        changed.enabled = true
        changed.uploadTreatments = false
        changed.environment = .integration
        changed.clientId = " my-client "
        changed.redirectURI = "my.app://cb"
        changed.backfillDays = 7
        store.settings = changed
        XCTAssertEqual(store.settings, changed)
        XCTAssertEqual(store.settings.effectiveClientId, "my-client")
        XCTAssertEqual(store.settings.callbackScheme, "my.app")

        changed.backfillDays = 9
        store.settings = changed
        XCTAssertEqual(store.settings.backfillDays, 14)
    }

    func testStateRoundTripAndSignOut() {
        let store = makeStore(signedInUntil: t0)
        XCTAssertEqual(store.state, TidepoolState())
        store.updateState {
            $0.datasetId = "upid_x"
            $0.cursor = self.t0
            $0.uploadedCount = 5
        }
        XCTAssertEqual(store.state.datasetId, "upid_x")
        XCTAssertEqual(store.state.cursor, t0)
        XCTAssertNotNil(store.session)
        store.signOut()
        XCTAssertNil(store.session)
        XCTAssertEqual(store.state, TidepoolState())
    }

    func testDeviceIdIsCreatedOnceAndKept() {
        let store = makeStore()
        let first = store.deviceId
        XCTAssertTrue(first.hasPrefix("xDrip4iOS-"))
        XCTAssertEqual(first.count, "xDrip4iOS-".count + 8)
        XCTAssertEqual(store.deviceId, first)
    }

    // MARK: Engine

    func testNotSignedInSendsNothing() async {
        let store = makeStore()
        let transport = FakeTidepoolTransport()
        let result = await engine(store: store, transport: transport, source: FakeTidepoolSource(), clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .notSignedIn)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFirstRunOpensTheDataSetAndSendsEveryReadingInBatches() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 1200, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()

        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.readings, 1200)
        XCTAssertEqual(result.treatments, 0)
        XCTAssertEqual(transport.requests(path: "/v1/users/user-1/data_sets", method: "GET").count, 1)
        let creates = transport.requests(path: "/v1/users/user-1/data_sets", method: "POST")
        XCTAssertEqual(creates.count, 1)
        XCTAssertEqual(FakeTidepoolTransport.jsonObject(creates[0])["dataSetType"] as? String, "continuous")
        XCTAssertEqual((FakeTidepoolTransport.jsonObject(creates[0])["client"] as? [String: String])?["name"], "org.test.app")

        let uploads = transport.dataRequests()
        XCTAssertEqual(uploads.map { $0.url?.path ?? "" }, ["/v1/datasets/upid_new/data", "/v1/datasets/upid_new/data"])
        XCTAssertEqual(uploads.map { FakeTidepoolTransport.jsonArray($0).count }, [1000, 200])
        XCTAssertEqual(uploads[0].value(forHTTPHeaderField: "X-Tidepool-Session-Token"), "access-1")
        let first = FakeTidepoolTransport.jsonArray(uploads[0])[0]
        XCTAssertEqual(first["type"] as? String, "cbg")
        XCTAssertEqual(first["time"] as? String, "2027-01-14T12:00:00.000Z")
        XCTAssertEqual(first["deviceTime"] as? String, "2027-01-14T13:00:00")
        XCTAssertEqual((first["origin"] as? [String: String])?["id"], "r0")
        let last = FakeTidepoolTransport.jsonArray(uploads[1])[199]
        XCTAssertEqual(last["time"] as? String, "2027-01-15T07:59:00.000Z")

        let state = store.state
        XCTAssertEqual(state.datasetId, "upid_new")
        XCTAssertEqual(state.owner, expectedOwner())
        XCTAssertEqual(state.cursor, t0)
        XCTAssertEqual(state.uploadedCount, 1200)
        XCTAssertEqual(state.lastSuccessAt, t0)
        XCTAssertEqual(state.lastAttemptAt, t0)
        XCTAssertNil(state.lastError)
    }

    func testLaterRunStartsThreeHoursBeforeTheCursorAndKeepsTheDataSet() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(7200))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 3, endingAt: t0)
        let clock = TestClock(t0)
        let engine = self.engine(store: store, transport: transport, source: source, clock: clock)
        _ = await engine.run()

        clock.now = t0.addingTimeInterval(1800)
        source.allReadings.append(TidepoolReadingSample(id: "late", date: t0.addingTimeInterval(1500), mgdl: 140))
        let second = await engine.run()

        XCTAssertEqual(source.readingQueries.last?.after, t0.addingTimeInterval(-3 * 3600))
        XCTAssertEqual(source.readingQueries.last?.until, t0.addingTimeInterval(1800))
        // the three readings of the first run are inside the three hours and go again, Tidepool replaces them by origin id
        XCTAssertEqual(second.readings, 4)
        XCTAssertEqual(transport.requests(path: "/v1/users/user-1/data_sets", method: "GET").count, 1)
        XCTAssertEqual(transport.requests(path: "/v1/users/user-1/data_sets", method: "POST").count, 1)
        XCTAssertEqual(store.state.cursor, t0.addingTimeInterval(1800))
        XCTAssertEqual(store.state.uploadedCount, 7)
    }

    func testAnExistingContinuousDataSetIsReused() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler(existing: "upid_exist")
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 2, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.readings, 2)
        XCTAssertTrue(transport.requests(path: "/v1/users/user-1/data_sets", method: "POST").isEmpty)
        XCTAssertEqual(transport.dataRequests().first?.url?.path, "/v1/datasets/upid_exist/data")
        XCTAssertEqual(store.state.datasetId, "upid_exist")
    }

    func testNothingNewStillMovesTheCursor() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let result = await engine(store: store, transport: transport, source: FakeTidepoolSource(), clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .nothingNew)
        XCTAssertTrue(transport.dataRequests().isEmpty)
        XCTAssertEqual(store.state.cursor, t0)
        XCTAssertEqual(store.state.lastSuccessAt, t0)
    }

    func testAnExpiredTokenIsRefreshedFirst() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 1, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .uploaded)
        let tokenRequests = transport.requests(path: "/realms/tidepool/protocol/openid-connect/token", method: "POST")
        XCTAssertEqual(tokenRequests.count, 1)
        XCTAssertEqual(String(data: tokenRequests[0].httpBody ?? Data(), encoding: .utf8),
                       "grant_type=refresh_token&client_id=xdrip&refresh_token=refresh-1")
        XCTAssertEqual(transport.dataRequests().first?.value(forHTTPHeaderField: "X-Tidepool-Session-Token"), "access-2")
        XCTAssertEqual(store.session?.accessToken, "access-2")
        XCTAssertEqual(store.session?.refreshToken, "refresh-2")
        XCTAssertEqual(store.session?.accessExpiresAt, t0.addingTimeInterval(300))
    }

    func testA401IsAnsweredWithOneRefreshAndOneRetry() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        let normal = standardHandler()
        var uploadsSeen = 0
        transport.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/data") && request.httpMethod == "POST" {
                uploadsSeen += 1
                if uploadsSeen == 1 { return (401, "{}") }
            }
            return normal(request)
        }
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 2, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .uploaded)
        let uploads = transport.dataRequests()
        XCTAssertEqual(uploads.count, 2)
        XCTAssertEqual(uploads[0].value(forHTTPHeaderField: "X-Tidepool-Session-Token"), "access-1")
        XCTAssertEqual(uploads[1].value(forHTTPHeaderField: "X-Tidepool-Session-Token"), "access-2")
        XCTAssertEqual(transport.requests(path: "/realms/tidepool/protocol/openid-connect/token", method: "POST").count, 1)
    }

    func testARefusedRefreshTokenSignsOut() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(-10))
        let transport = FakeTidepoolTransport()
        transport.handler = { _ in (400, "{\"error\":\"invalid_grant\"}") }
        let result = await engine(store: store, transport: transport, source: FakeTidepoolSource(), clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .notSignedIn)
        XCTAssertNil(store.session)
        XCTAssertEqual(store.state.lastError, TidepoolFailure.signedOut.message)
    }

    func testADatumTidepoolRefusesIsFoundByHalvingAndSkipped() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        let normal = standardHandler()
        transport.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/data"), request.httpMethod == "POST",
               String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("\"BAD\"") == true {
                return (400, "{\"errors\":[{\"code\":\"value-out-of-range\",\"detail\":\"Value out of range\",\"source\":{\"pointer\":\"/0/value\"}}]}")
            }
            return normal(request)
        }
        let source = FakeTidepoolSource()
        source.allReadings = [
            TidepoolReadingSample(id: "r0", date: t0.addingTimeInterval(-240), mgdl: 100),
            TidepoolReadingSample(id: "r1", date: t0.addingTimeInterval(-180), mgdl: 101),
            TidepoolReadingSample(id: "BAD", date: t0.addingTimeInterval(-120), mgdl: 102),
            TidepoolReadingSample(id: "r3", date: t0.addingTimeInterval(-60), mgdl: 103)
        ]
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(result.readings, 3)
        XCTAssertEqual(result.rejected, 1)
        // 4 together, 2 + 2, then the failing pair as 1 + 1
        XCTAssertEqual(transport.dataRequests().map { FakeTidepoolTransport.jsonArray($0).count }, [4, 2, 2, 1, 1])
        XCTAssertEqual(store.state.rejectedCount, 1)
        XCTAssertEqual(store.state.lastRejection, "Value out of range (/0/value)")
        XCTAssertEqual(store.state.cursor, t0)
    }

    func testADataSetThatIsGoneIsReplacedOnce() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        store.updateState {
            $0.owner = self.expectedOwner()
            $0.datasetId = "upid_old"
        }
        let transport = FakeTidepoolTransport()
        let normal = standardHandler(datasetId: "upid_new")
        transport.handler = { request in
            if request.url?.path == "/v1/datasets/upid_old/data" { return (404, "{}") }
            return normal(request)
        }
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 2, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.outcome, .uploaded)
        XCTAssertEqual(transport.dataRequests().map { $0.url?.path ?? "" }, ["/v1/datasets/upid_old/data", "/v1/datasets/upid_new/data"])
        XCTAssertEqual(transport.requests(path: "/v1/users/user-1/data_sets", method: "POST").count, 1)
        XCTAssertEqual(store.state.datasetId, "upid_new")
    }

    func testAServerErrorKeepsTheCursorAndIsRemembered() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        let normal = standardHandler()
        transport.handler = { request in
            if (request.url?.path ?? "").hasSuffix("/data") { return (500, "{}") }
            return normal(request)
        }
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 2, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        let message = TidepoolFailure.http(500, HTTPURLResponse.localizedString(forStatusCode: 500)).message
        XCTAssertEqual(result.outcome, .failed(message))
        XCTAssertNil(store.state.cursor)
        XCTAssertEqual(store.state.lastError, message)
        XCTAssertNil(store.state.lastSuccessAt)
        XCTAssertEqual(store.state.uploadedCount, 0)
    }

    func testTreatmentsAreSentWithTheReadingsAndCanBeSwitchedOff() async {
        func sample(_ id: String, _ seconds: Double, _ kind: TidepoolTreatmentSample.Kind, _ value: Double) -> TidepoolTreatmentSample {
            TidepoolTreatmentSample(id: id, date: t0.addingTimeInterval(seconds), kind: kind, value: value)
        }
        let treatments = [sample("t-carbs", -3400, .carbs, 45), sample("t-bolus", -3500, .insulin, 4.5), sample("t-check", -3600, .bgCheck, 98)]

        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        source.allReadings = [TidepoolReadingSample(id: "r0", date: t0.addingTimeInterval(-3700), mgdl: 110)]
        source.allTreatments = treatments
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.readings, 1)
        XCTAssertEqual(result.treatments, 3)
        let types = transport.dataRequests().flatMap { FakeTidepoolTransport.jsonArray($0) }.map { $0["type"] as? String ?? "" }
        XCTAssertEqual(types, ["cbg", "smbg", "bolus", "food"])

        let quietStore = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        var settings = quietStore.settings
        settings.backfillDays = 1
        settings.uploadTreatments = false
        quietStore.settings = settings
        let quietTransport = FakeTidepoolTransport()
        quietTransport.handler = standardHandler()
        let quietSource = FakeTidepoolSource()
        quietSource.allReadings = source.allReadings
        quietSource.allTreatments = treatments
        let quiet = await engine(store: quietStore, transport: quietTransport, source: quietSource, clock: TestClock(t0)).run()
        XCTAssertEqual(quiet.treatments, 0)
        XCTAssertTrue(quietSource.treatmentQueries.isEmpty)
    }

    func testLaterRunsLookBackADayForTreatmentsEnteredLate() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(7200))
        oneDay(store)
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        let clock = TestClock(t0)
        let engine = self.engine(store: store, transport: transport, source: source, clock: clock)
        _ = await engine.run()
        // the first run has no cursor: it looks at the same range as the readings
        XCTAssertEqual(source.treatmentQueries.first?.after, t0.addingTimeInterval(-86_400))

        clock.now = t0.addingTimeInterval(600)
        _ = await engine.run()
        // cursor t0 - 3 hours - 24 hours
        XCTAssertEqual(source.treatmentQueries.last?.after, t0.addingTimeInterval(-3 * 3600 - 86_400))
    }

    func testAnotherAccountStartsFromScratch() async {
        let store = makeStore(signedInUntil: t0.addingTimeInterval(3600))
        oneDay(store)
        store.updateState {
            $0.owner = "production|someone-else|org.test.app"
            $0.datasetId = "upid_other"
            $0.cursor = self.t0.addingTimeInterval(-100)
            $0.uploadedCount = 99
        }
        let transport = FakeTidepoolTransport()
        transport.handler = standardHandler()
        let source = FakeTidepoolSource()
        source.allReadings = readings(count: 1, endingAt: t0)
        let result = await engine(store: store, transport: transport, source: source, clock: TestClock(t0)).run()
        XCTAssertEqual(result.readings, 1)
        XCTAssertEqual(transport.requests(path: "/v1/users/user-1/data_sets", method: "GET").count, 1)
        XCTAssertEqual(store.state.owner, expectedOwner())
        XCTAssertEqual(store.state.datasetId, "upid_new")
        XCTAssertEqual(store.state.uploadedCount, 1)
    }
}
