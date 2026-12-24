//
//  NightscoutFollowerGapFillTests.swift
//  xdripTests
//
//  Created by Paul Plant on 13/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
@testable import xdrip

final class NightscoutFollowerGapFillTests: XCTestCase {
    private let site = "https://example.com"
    private let auditEnd = Date(timeIntervalSince1970: 2_000_000_000)

    @MainActor
    func testFollowerDownloadUsesLatestCalculatedReadingIncludingSuppressedReadings() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let accessor = BgReadingsAccessor(coreDataManager: core)
        let cutoff = auditEnd.addingTimeInterval(-24 * 3600)

        func insert(_ date: Date, value: Double, suppressed: Bool = false) {
            let reading = BgReading(timeStamp: date, sensor: nil, calibration: nil, rawData: 0,
                deviceName: "Nightscout", nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = value
            reading.isSuppressedByFiveMinuteCadence = suppressed
        }

        XCTAssertNil(accessor.latestCalculatedReadingTimestamp(after: cutoff))
        insert(cutoff, value: 100)
        insert(auditEnd, value: 0)
        XCTAssertNil(accessor.latestCalculatedReadingTimestamp(after: cutoff))

        let previous = auditEnd.addingTimeInterval(-300)
        insert(previous, value: 105)
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertEqual(accessor.latestCalculatedReadingTimestamp(after: cutoff), previous)

        let latest = auditEnd.addingTimeInterval(-60)
        insert(latest, value: 110, suppressed: true)
        XCTAssertEqual(accessor.latestCalculatedReadingTimestamp(after: cutoff), latest)
    }

    func testInitialAuditCoversExactlySeventyTwoHours() {
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: nil,
            storedSite: nil,
            currentSite: site
        )

        XCTAssertTrue(window.isInitial)
        XCTAssertEqual(window.interval.end, auditEnd)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testMatchingCheckpointUsesThirtyMinuteOverlap() {
        let checkpoint = auditEnd.addingTimeInterval(-4 * 60 * 60)
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: checkpoint,
            storedSite: site,
            currentSite: site
        )

        XCTAssertFalse(window.isInitial)
        XCTAssertEqual(window.interval.start, checkpoint.addingTimeInterval(-30 * 60))
        XCTAssertEqual(window.interval.end, auditEnd)
    }

    func testIncrementalAuditNeverExceedsSeventyTwoHours() {
        let oldCheckpoint = auditEnd.addingTimeInterval(-7 * 24 * 60 * 60)
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: oldCheckpoint,
            storedSite: site,
            currentSite: site
        )

        XCTAssertFalse(window.isInitial)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testChangedSiteAndFutureCheckpointUseInitialWindow() {
        let changedSite = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: auditEnd.addingTimeInterval(-60),
            storedSite: "https://other.example.com",
            currentSite: site
        )
        let futureCheckpoint = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: auditEnd.addingTimeInterval(60),
            storedSite: site,
            currentSite: site
        )

        XCTAssertTrue(changedSite.isInitial)
        XCTAssertTrue(futureCheckpoint.isInitial)
        XCTAssertEqual(changedSite.interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(futureCheckpoint.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testInvalidCheckpointUsesInitialWindow() {
        let window = NightscoutFollowerGapFillService.auditWindow(
            endingAt: auditEnd,
            lastSuccessfulEnd: Date(timeIntervalSinceReferenceDate: .nan),
            storedSite: site,
            currentSite: site
        )

        XCTAssertTrue(window.isInitial)
        XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testExactlyFifteenMinuteGapIsIgnoredAndLargerGapIsFilled() {
        let start = auditEnd.addingTimeInterval(-60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)
        let timestamps = [
            start,
            start.addingTimeInterval(15 * 60),
            start.addingTimeInterval(30 * 60 + 1),
            start.addingTimeInterval(45 * 60)
        ]

        let gaps = NightscoutFollowerGapFillService.gapFillIntervals(timestamps: timestamps, in: interval)

        XCTAssertEqual(gaps, [
            DateInterval(
                start: start.addingTimeInterval(15 * 60),
                end: start.addingTimeInterval(30 * 60 + 1)
            )
        ])
    }

    func testLeadingAndInternalGapsAreFilledButTrailingGapIsIgnored() {
        let start = auditEnd.addingTimeInterval(-60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)
        let first = start.addingTimeInterval(20 * 60)
        let second = first.addingTimeInterval(5 * 60)
        let third = second.addingTimeInterval(20 * 60)

        let gaps = NightscoutFollowerGapFillService.gapFillIntervals(
            timestamps: [third, first, second],
            in: interval
        )

        XCTAssertEqual(gaps, [
            DateInterval(start: start, end: first),
            DateInterval(start: second, end: third)
        ])
    }

    func testEmptyLocalWindowFillsCompleteAuditInterval() {
        let interval = DateInterval(start: auditEnd.addingTimeInterval(-60 * 60), end: auditEnd)

        XCTAssertEqual(
            NightscoutFollowerGapFillService.gapFillIntervals(timestamps: [], in: interval),
            [interval]
        )
    }

    func testLegacyCheckpointMigratesAsGlucoseCoverageOnly() {
        let legacyEnd = auditEnd.addingTimeInterval(-60 * 60)

        let coverage = NightscoutFollowerGapFillService.migratedCoverage(
            storedCoverage: nil,
            legacyEnd: legacyEnd,
            legacySite: site,
            currentSite: site
        )

        XCTAssertEqual(coverage.site, site)
        XCTAssertEqual(coverage.bgReadingsEnd, legacyEnd)
        XCTAssertNil(coverage.treatmentsEnd)
        XCTAssertNil(coverage.deviceStatusEnd)
        XCTAssertNil(coverage.profilesEnd)
    }

    func testChangedSiteDoesNotMigrateLegacyCoverage() {
        let coverage = NightscoutFollowerGapFillService.migratedCoverage(
            storedCoverage: nil,
            legacyEnd: auditEnd.addingTimeInterval(-60),
            legacySite: "https://other.example.com",
            currentSite: site
        )

        XCTAssertEqual(coverage, .init(site: site))
    }

    func testFreshCoveragePlansAllEnabledResourcesForSeventyTwoHours() {
        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertEqual(Set(plan.windows.keys), Set(NightscoutFollowerGapFillService.Resource.allCases))
        for window in plan.windows.values {
            XCTAssertTrue(window.isInitial)
            XCTAssertEqual(window.interval.duration, 72 * 60 * 60, accuracy: 0.001)
        }
    }

    func testExistingGlucoseCheckpointDoesNotSuppressInitialSparseRecovery() throws {
        let recent = auditEnd.addingTimeInterval(-5 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: recent
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertNil(plan.windows[.bgReadings])
        XCTAssertEqual(try XCTUnwrap(plan.windows[.treatments]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(plan.windows[.deviceStatus]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(plan.windows[.profiles]).interval.duration, 72 * 60 * 60, accuracy: 0.001)
    }

    func testIncrementalSparseRecoveryUsesThirtyMinuteOverlap() {
        let checkpoint = auditEnd.addingTimeInterval(-2 * 60 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: checkpoint,
            treatmentsEnd: checkpoint,
            deviceStatusEnd: checkpoint,
            profilesEnd: checkpoint
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        for window in plan.windows.values {
            XCTAssertFalse(window.isInitial)
            XCTAssertEqual(window.interval.start, checkpoint.addingTimeInterval(-30 * 60))
            XCTAssertEqual(window.interval.end, auditEnd)
        }
    }

    func testPolicyGatesSparseResources() {
        let noTherapy = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: false,
            importsStatus: false
        )
        let treatmentsOnly = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: .init(site: site),
            importsTreatments: true,
            importsStatus: false
        )

        XCTAssertEqual(Set(noTherapy.windows.keys), [.bgReadings])
        XCTAssertEqual(Set(treatmentsOnly.windows.keys), [.bgReadings, .treatments])
    }

    func testRecentSuccessfulEndpointsAreCoalesced() {
        let recent = auditEnd.addingTimeInterval(-5 * 60)
        let coverage = NightscoutFollowerGapFillService.CoverageState(
            site: site,
            bgReadingsEnd: recent,
            treatmentsEnd: recent,
            deviceStatusEnd: recent,
            profilesEnd: recent
        )

        let plan = NightscoutFollowerGapFillService.recoveryPlan(
            endingAt: auditEnd,
            site: site,
            coverage: coverage,
            importsTreatments: true,
            importsStatus: true
        )

        XCTAssertTrue(plan.isEmpty)
    }

    func testProfileRecoveryIncludesBaselineAndInWindowChanges() {
        let start = auditEnd.addingTimeInterval(-72 * 60 * 60)
        let interval = DateInterval(start: start, end: auditEnd)

        func profile(id: String, startDate: Date) -> NightscoutProfile {
            var profile = NightscoutProfile()
            profile.id = id
            profile.startDate = startDate
            return profile
        }

        let old = profile(id: "old", startDate: start.addingTimeInterval(-48 * 60 * 60))
        let baseline = profile(id: "baseline", startDate: start.addingTimeInterval(-60 * 60))
        let firstChange = profile(id: "first", startDate: start.addingTimeInterval(60 * 60))
        let secondChange = profile(id: "second", startDate: auditEnd.addingTimeInterval(-60 * 60))
        let atEnd = profile(id: "end", startDate: auditEnd)

        let selected = NightscoutImportService.profilesForFollowerRecovery(
            [secondChange, old, atEnd, firstChange, baseline],
            in: interval
        )

        XCTAssertEqual(selected.map(\.id), ["baseline", "first", "second"])
    }
}

/// Nightscout uploads each new reading by default in this fork; an explicit choice is kept.
final class NightscoutUploadEveryReadingDefaultTests: XCTestCase {
    func testUploadEveryReadingDefaultsToOnAndKeepsAnExplicitChoice() {
        let suite = "NightscoutUploadEveryReadingDefaultTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(defaults.storeFrequentReadingsInNightscout)
        defaults.storeFrequentReadingsInNightscout = false
        XCTAssertFalse(defaults.storeFrequentReadingsInNightscout)
        defaults.storeFrequentReadingsInNightscout = true
        XCTAssertTrue(defaults.storeFrequentReadingsInNightscout)
    }
}

/// Nightscout API v3 reads for follower mode (`NightscoutFollowerV3`).
///
/// Expected values for URLs, the response envelope, server messages and the bearer token cache come from running the unchanged
/// JugglucoNG `NightscoutFollowerV3.kt` on the JVM (`$` is written `%24` there and here through `encodedQuery`; the token exchange was
/// served by a local HTTP server and the cache observed by the number of requests it received). Fork-only behaviour (limit clamp,
/// translated v1 reads, `Authorization.apply`, profile identity) is asserted from its definition.
final class NightscoutFollowerV3Tests: XCTestCase {

    private let baseURL = URL(string: "https://ns.example.com")!

    override func setUp() {
        super.setUp()
        NightscoutFollowerV3.tokens.clear()
        NightscoutV3StubProtocol.reset()
    }

    override func tearDown() {
        NightscoutFollowerV3.tokens.clear()
        NightscoutV3StubProtocol.reset()
        super.tearDown()
    }

    /// the query the way JugglucoNG writes it: every character but letters, digits and `-._~` percent-encoded
    private func encodedQuery(_ items: [URLQueryItem]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func part(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        return items.map { "\(part($0.name))=\(part($0.value ?? ""))" }.joined(separator: "&")
    }

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NightscoutV3StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    // MARK: - when API v3 is used

    func testApiV3IsUsedOnlyByAFollowerReadingNightscout() {
        XCTAssertTrue(NightscoutFollowerV3.isEnabled(useApiV3: true, isMaster: false, followerDataSourceType: .nightscout))
        XCTAssertFalse(NightscoutFollowerV3.isEnabled(useApiV3: false, isMaster: false, followerDataSourceType: .nightscout))
        XCTAssertFalse(NightscoutFollowerV3.isEnabled(useApiV3: true, isMaster: true, followerDataSourceType: .nightscout))
        XCTAssertFalse(NightscoutFollowerV3.isEnabled(useApiV3: true, isMaster: false, followerDataSourceType: .libreLinkUp))
    }

    func testTheSettingIsOffByDefaultAndKeepsAnExplicitChoice() {
        let suite = "NightscoutFollowerV3TestsDefaults"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(defaults.nightscoutFollowerUseApiV3)
        defaults.nightscoutFollowerUseApiV3 = true
        XCTAssertTrue(defaults.nightscoutFollowerUseApiV3)
    }

    // MARK: - query shapes

    func testEntriesQueriesMatchJugglucoNG() {
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.entriesQueryItems(count: 1000, type: "sgv", gteMillis: nil, ltMillis: nil)),
            "limit=1000&sort%24desc=date&type%24eq=sgv"
        )
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.entriesQueryItems(count: 1000, type: "sgv", gteMillis: 1_700_000_000_000, ltMillis: nil)),
            "limit=1000&sort%24desc=date&type%24eq=sgv&date%24gte=1700000000000"
        )
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.entriesQueryItems(count: 1000, type: "sgv", gteMillis: 1_700_000_000_000, ltMillis: 1_700_003_600_000)),
            "limit=1000&sort%24desc=date&type%24eq=sgv&date%24gte=1700000000000&date%24lt=1700003600000"
        )
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.entriesQueryItems(count: 25, type: "sgv", gteMillis: nil, ltMillis: 1_700_003_600_000)),
            "limit=25&sort%24desc=date&type%24eq=sgv&date%24lt=1700003600000"
        )
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.entriesQueryItems(count: 512, type: "mbg", gteMillis: nil, ltMillis: nil)),
            "limit=512&sort%24desc=date&type%24eq=mbg"
        )
    }

    func testTreatmentsAndDeviceStatusQueriesMatchJugglucoNG() {
        XCTAssertEqual(encodedQuery(NightscoutFollowerV3.treatmentsQueryItems(count: 512)), "limit=512&sort%24desc=date&fields=_all")
        XCTAssertEqual(encodedQuery(NightscoutFollowerV3.deviceStatusQueryItems(count: 10)), "limit=10&sort%24desc=date&fields=_all")
    }

    func testRangeQueryUsesTheSameFilterShapeAsEntries() {
        XCTAssertEqual(
            encodedQuery(NightscoutFollowerV3.rangeQueryItems(field: "date", gte: "1700000000000", lt: "1700003600000")),
            "date%24gte=1700000000000&date%24lt=1700003600000"
        )
        XCTAssertEqual(
            NightscoutFollowerV3.rangeQueryItems(field: "created_at", gte: "a", lt: "b").map(\.name),
            ["created_at$gte", "created_at$lt"]
        )
    }

    func testACountAboveWhatAServerAnswersIsCutToTheMaximum() {
        XCTAssertEqual(NightscoutFollowerV3.maximumLimit, 1_000)
        let items = NightscoutFollowerV3.entriesQueryItems(count: 2_000, type: "sgv", gteMillis: nil, ltMillis: nil)
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "1000")
        let none = NightscoutFollowerV3.entriesQueryItems(count: 0, type: "sgv", gteMillis: nil, ltMillis: nil)
        XCTAssertEqual(none.first(where: { $0.name == "limit" })?.value, "1")
    }

    func testTheLiveFollowerEndpointCarriesTheV3Query() throws {
        let endpoint = try XCTUnwrap(Endpoint.getEndpointForLatestNSEntriesV3(
            hostAndScheme: "https://ns.example.com",
            count: 1_000,
            minimumTimeStamp: Date(timeIntervalSince1970: 1_700_000_000)
        ))
        XCTAssertEqual(endpoint.host, "ns.example.com")
        XCTAssertEqual(endpoint.scheme, .https)
        XCTAssertEqual(endpoint.path, "/api/v3/entries")
        XCTAssertEqual(encodedQuery(endpoint.queryItems), "limit=1000&sort%24desc=date&type%24eq=sgv&date%24gte=1700000000000")
        // the credentials are not part of the query
        XCTAssertNil(endpoint.queryItems.first(where: { $0.name == "token" }))
    }

    func testEndpointBaseURLHasNoPathOrQuery() {
        let endpoint = Endpoint(host: "ns.example.com", scheme: .https, path: "/api/v3/entries", queryItems: [URLQueryItem(name: "limit", value: "1")], port: 8443)
        XCTAssertEqual(endpoint.baseURL?.absoluteString, "https://ns.example.com:8443")
        let withoutPort = Endpoint(host: "ns.example.com", scheme: .http, path: "/x", queryItems: [], port: 0)
        XCTAssertEqual(withoutPort.baseURL?.absoluteString, "http://ns.example.com")
    }

    func testOnlyDeviceStatusAndProfileReadsHaveAV3Form() throws {
        let deviceStatus = try XCTUnwrap(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/devicestatus", queryItems: [URLQueryItem(name: "count", value: "10")]))
        XCTAssertEqual(deviceStatus.path, "/api/v3/devicestatus")
        XCTAssertEqual(encodedQuery(deviceStatus.queryItems), "limit=10&sort%24desc=date&fields=_all")

        // v1 answers 10 documents when no count is given
        let withoutCount = try XCTUnwrap(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/devicestatus", queryItems: nil))
        XCTAssertEqual(encodedQuery(withoutCount.queryItems), "limit=10&sort%24desc=date&fields=_all")

        let fewer = try XCTUnwrap(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/devicestatus", queryItems: [URLQueryItem(name: "count", value: "3")]))
        XCTAssertEqual(encodedQuery(fewer.queryItems), "limit=3&sort%24desc=date&fields=_all")

        let profile = try XCTUnwrap(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/profile", queryItems: nil))
        XCTAssertEqual(profile.path, "/api/v3/profile")
        XCTAssertTrue(profile.queryItems.isEmpty)

        // the treatment sync also writes and needs the v1 `_id`
        XCTAssertNil(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/treatments", queryItems: nil))
        XCTAssertNil(NightscoutFollowerV3.translatedRead(v1Path: "/api/v1/entries.json", queryItems: nil))
    }

    // MARK: - response

    func testTheEnvelopeComesOffTheResult() throws {
        let body = Data(#"{"status":200,"result":[{"sgv":120,"date":1700000000000}]}"#.utf8)
        let array = try XCTUnwrap(try JSONSerialization.jsonObject(with: NightscoutFollowerV3.unwrappedBody(body)) as? [[String: Any]])
        XCTAssertEqual(array.count, 1)
        XCTAssertEqual(array[0]["sgv"] as? Int, 120)
        XCTAssertEqual(array[0]["date"] as? Int64, 1_700_000_000_000)

        XCTAssertEqual(String(data: NightscoutFollowerV3.unwrappedBody(Data(#"{"status":200,"result":[]}"#.utf8)), encoding: .utf8), "[]")
    }

    func testABodyThatIsAlreadyAnArrayPassesThroughTrimmed() {
        XCTAssertEqual(String(data: NightscoutFollowerV3.unwrappedBody(Data("  [{\"sgv\":120}]  ".utf8)), encoding: .utf8), "[{\"sgv\":120}]")
        XCTAssertEqual(NightscoutFollowerV3.unwrappedBody(Data("   ".utf8)), Data())
        XCTAssertEqual(String(data: NightscoutFollowerV3.unwrappedBody(Data("Not Found".utf8)), encoding: .utf8), "Not Found")
    }

    func testAnEnvelopeWithoutAResultArrayIsEmpty() {
        for body in [#"{"status":200}"#, #"{"status":200,"result":{"a":1}}"#, "{bad"] {
            XCTAssertEqual(String(data: NightscoutFollowerV3.unwrappedBody(Data(body.utf8)), encoding: .utf8), "[]", body)
        }
    }

    func testTheServerMessageNamesTheMissingPermission() {
        func message(_ body: String) -> String { NightscoutFollowerV3.serverMessage(from: Data(body.utf8)) }
        XCTAssertEqual(message(#"{"status":403,"message":"Missing permission api:entries:read"}"#), "Missing permission api:entries:read")
        XCTAssertEqual(message(#"{"status":400,"description":"Parameter limit out of tolerance"}"#), "Parameter limit out of tolerance")
        XCTAssertEqual(message(#"{"message":"  ","description":"fallback"}"#), "fallback")
        XCTAssertEqual(message(#"{"status":500}"#), #"{"status":500}"#)
        XCTAssertEqual(message("  Unauthorized  "), "Unauthorized")
        XCTAssertEqual(message(String(repeating: "x", count: 200)).count, 160)
        XCTAssertEqual(message("{oops"), "{oops")
    }

    // MARK: - bearer token

    func testTheExchangeURLCarriesTheAccessToken() {
        XCTAssertEqual(
            NightscoutFollowerV3.exchangeURL(baseURL: baseURL, accessToken: "tok-1")?.absoluteString,
            "https://ns.example.com/api/v2/authorization/request/tok-1"
        )
        // a site served below a path keeps it; a trailing slash does not double
        XCTAssertEqual(
            NightscoutFollowerV3.exchangeURL(baseURL: URL(string: "https://ns.example.com/site/")!, accessToken: "tok-1")?.absoluteString,
            "https://ns.example.com/site/api/v2/authorization/request/tok-1"
        )
        XCTAssertEqual(
            NightscoutFollowerV3.exchangeURL(baseURL: baseURL, accessToken: "a b/c")?.absoluteString,
            "https://ns.example.com/api/v2/authorization/request/a%20b%2Fc"
        )
    }

    func testTheExpiryIsTheServersMinusOneMinute() throws {
        let now = Date(timeIntervalSince1970: 1_699_990_000)
        let body = Data(#"{"token":"jwtA","exp":1700000000}"#.utf8)
        let token = try XCTUnwrap(NightscoutFollowerV3.parseExchange(data: body, baseURL: "https://ns.example.com", accessToken: "tok-1", now: now))
        XCTAssertEqual(token.header, "Bearer jwtA")
        XCTAssertEqual(token.expiresAt, Date(timeIntervalSince1970: 1_699_999_940))

        // one millisecond before it the token is still used, at it the token is exchanged again
        NightscoutFollowerV3.tokens.store(token)
        XCTAssertNotNil(NightscoutFollowerV3.tokens.token(baseURL: "https://ns.example.com", accessToken: "tok-1", now: Date(timeIntervalSince1970: 1_699_999_939.999)))
        XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: "https://ns.example.com", accessToken: "tok-1", now: Date(timeIntervalSince1970: 1_699_999_940)))
    }

    func testAnExpiryAsTextCountsLikeANumber() throws {
        let body = Data(#"{"token":"jwtStrExp","exp":"1700000000"}"#.utf8)
        let token = try XCTUnwrap(NightscoutFollowerV3.parseExchange(data: body, baseURL: "b", accessToken: "t", now: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(token.expiresAt, Date(timeIntervalSince1970: 1_699_999_940))
    }

    func testWithoutAnExpiryTheTokenLastsThirtyMinutes() throws {
        let now = Date(timeIntervalSince1970: 1_699_990_000)
        for body in [#"{"token":"jwtNoExp"}"#, #"{"token":"jwtZeroExp","exp":0}"#] {
            NightscoutFollowerV3.tokens.clear()
            let token = try XCTUnwrap(NightscoutFollowerV3.parseExchange(data: Data(body.utf8), baseURL: "b", accessToken: "t", now: now))
            NightscoutFollowerV3.tokens.store(token)
            XCTAssertNotNil(NightscoutFollowerV3.tokens.token(baseURL: "b", accessToken: "t", now: now.addingTimeInterval(1_799.999)), body)
            XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: "b", accessToken: "t", now: now.addingTimeInterval(1_800)), body)
        }
    }

    func testAnAnswerWithoutAUsableTokenIsNoToken() {
        let now = Date()
        for body in [#"{"sub":"x"}"#, #"{"token":"  "}"#, "not json"] {
            XCTAssertNil(NightscoutFollowerV3.parseExchange(data: Data(body.utf8), baseURL: "b", accessToken: "t", now: now), body)
        }
    }

    func testACachedTokenBelongsToItsServerAndAccessToken() throws {
        let now = Date(timeIntervalSince1970: 1_699_990_000)
        let body = Data(#"{"token":"jwtA","exp":1700000000}"#.utf8)
        NightscoutFollowerV3.tokens.store(try XCTUnwrap(NightscoutFollowerV3.parseExchange(data: body, baseURL: "https://a.example.com", accessToken: "tok-1", now: now)))

        XCTAssertNotNil(NightscoutFollowerV3.tokens.token(baseURL: "https://a.example.com", accessToken: "tok-1", now: now))
        XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: "https://b.example.com", accessToken: "tok-1", now: now))
        XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: "https://a.example.com", accessToken: "tok-2", now: now))
    }

    func testOnlyTheRejectedTokenIsDropped() throws {
        let now = Date(timeIntervalSince1970: 1_699_990_000)
        let body = Data(#"{"token":"jwtA","exp":1700000000}"#.utf8)
        let token = try XCTUnwrap(NightscoutFollowerV3.parseExchange(data: body, baseURL: "b", accessToken: "t", now: now))
        NightscoutFollowerV3.tokens.store(token)

        // a newer token already replaced the rejected one: it is kept
        XCTAssertFalse(NightscoutFollowerV3.tokens.drop(rejectedHeader: "Bearer other"))
        XCTAssertNotNil(NightscoutFollowerV3.tokens.token(baseURL: "b", accessToken: "t", now: now))

        XCTAssertTrue(NightscoutFollowerV3.tokens.drop(rejectedHeader: token.header))
        XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: "b", accessToken: "t", now: now))
        XCTAssertFalse(NightscoutFollowerV3.tokens.drop(rejectedHeader: token.header))
    }

    func testTheAccessTokenIsExchangedOnceAndTheBearerCached() async throws {
        let now = Date(timeIntervalSince1970: 1_699_990_000)
        NightscoutV3StubProtocol.responder = { _ in (200, Data(#"{"token":"jwtA","exp":1700000000}"#.utf8)) }

        let first = await NightscoutFollowerV3.bearerHeader(baseURL: baseURL, accessToken: "tok-1", session: session(), now: now)
        let second = await NightscoutFollowerV3.bearerHeader(baseURL: baseURL, accessToken: "tok-1", session: session(), now: now.addingTimeInterval(1))

        XCTAssertEqual(first, "Bearer jwtA")
        XCTAssertEqual(second, "Bearer jwtA")
        let requests = NightscoutV3StubProtocol.recordedRequests()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.absoluteString, "https://ns.example.com/api/v2/authorization/request/tok-1")
        XCTAssertEqual(requests.first?.httpMethod, "GET")
    }

    func testARefusedExchangeCachesNothing() async {
        NightscoutV3StubProtocol.responder = { _ in (401, Data(#"{"message":"nope"}"#.utf8)) }

        let header = await NightscoutFollowerV3.bearerHeader(baseURL: baseURL, accessToken: "tok-5", session: session(), now: Date(timeIntervalSince1970: 1_699_990_000))

        XCTAssertNil(header)
        XCTAssertNil(NightscoutFollowerV3.tokens.token(baseURL: baseURL.absoluteString, accessToken: "tok-5", now: Date(timeIntervalSince1970: 1_699_990_000)))
    }

    // MARK: - authorization of a request

    func testAnAccessTokenBecomesABearerAndNothingElseIsSent() async {
        NightscoutV3StubProtocol.responder = { _ in (200, Data(#"{"token":"jwtA","exp":1700000000}"#.utf8)) }

        let authorization = await NightscoutFollowerV3.authorization(
            baseURL: baseURL, accessToken: "  tok-1  ", apiSecretHash: "hash", session: session(), now: Date(timeIntervalSince1970: 1_699_990_000)
        )

        XCTAssertEqual(authorization, NightscoutFollowerV3.Authorization(bearer: "Bearer jwtA", queryToken: nil, apiSecretHash: nil))
        // the token is trimmed before the exchange
        XCTAssertEqual(NightscoutV3StubProtocol.recordedRequests().first?.url?.lastPathComponent, "tok-1")
    }

    func testWhenTheExchangeFailsTheTokenAndSecretAreSentTheOldWay() async {
        NightscoutV3StubProtocol.responder = { _ in (500, Data()) }

        let authorization = await NightscoutFollowerV3.authorization(baseURL: baseURL, accessToken: "tok-1", apiSecretHash: "hash", session: session())

        XCTAssertEqual(authorization, NightscoutFollowerV3.Authorization(bearer: nil, queryToken: "tok-1", apiSecretHash: "hash"))
    }

    func testWithoutAnAccessTokenOnlyTheSecretCanBeSentAndNothingIsExchanged() async {
        for token in [nil, "", "   "] as [String?] {
            let authorization = await NightscoutFollowerV3.authorization(baseURL: baseURL, accessToken: token, apiSecretHash: "hash", session: session())
            XCTAssertEqual(authorization, NightscoutFollowerV3.Authorization(bearer: nil, queryToken: nil, apiSecretHash: "hash"))
        }
        XCTAssertTrue(NightscoutV3StubProtocol.recordedRequests().isEmpty)
    }

    func testABearerIsTheOnlyCredentialOnTheRequest() throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://ns.example.com/api/v3/entries?limit=1")))
        let applied = NightscoutFollowerV3.Authorization(bearer: "Bearer jwtA", queryToken: "ignored", apiSecretHash: "ignored").apply(to: request)

        XCTAssertEqual(applied.value(forHTTPHeaderField: "Authorization"), "Bearer jwtA")
        XCTAssertNil(applied.value(forHTTPHeaderField: "api-secret"))
        XCTAssertEqual(applied.url?.absoluteString, "https://ns.example.com/api/v3/entries?limit=1")
    }

    func testTheFallbackPutsTheTokenInTheQueryAndTheSecretInTheHeader() throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://ns.example.com/api/v3/entries?limit=1&token=old")))
        let applied = NightscoutFollowerV3.Authorization(bearer: nil, queryToken: "tok-1", apiSecretHash: "hash").apply(to: request)

        XCTAssertNil(applied.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(applied.value(forHTTPHeaderField: "api-secret"), "hash")
        let items = URLComponents(url: try XCTUnwrap(applied.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.filter { $0.name == "token" }.map(\.value), ["tok-1"])
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "1")
    }

    func testWithoutCredentialsTheRequestIsLeftAlone() throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://ns.example.com/api/v3/entries")))
        let applied = NightscoutFollowerV3.Authorization(bearer: nil, queryToken: nil, apiSecretHash: nil).apply(to: request)

        XCTAssertEqual(applied.url, request.url)
        XCTAssertNil(applied.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(applied.value(forHTTPHeaderField: "api-secret"))
    }

    // MARK: - documents

    func testAProfileDocumentFromV3HasAnIdentifierInsteadOfAnId() throws {
        func decode(_ json: String) throws -> NightscoutProfileResponse {
            try JSONDecoder().decode(NightscoutProfileResponse.self, from: Data(json.utf8))
        }
        let rest = #""defaultProfile":"Default","startDate":"2024-01-01T00:00:00.000Z","store":{}"#

        XCTAssertEqual(try decode(#"{"_id":"v1id",\#(rest)}"#).id, "v1id")
        XCTAssertEqual(try decode(#"{"identifier":"v3id",\#(rest)}"#).id, "v3id")
        // `_id` wins where both are there; neither gives an empty id, which the import replaces by the start date
        XCTAssertEqual(try decode(#"{"_id":"v1id","identifier":"v3id",\#(rest)}"#).id, "v1id")
        XCTAssertEqual(try decode("{\(rest)}").id, "")
    }
}

/// Answers the requests of `NightscoutFollowerV3Tests` and remembers them.
private final class NightscoutV3StubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var storedResponder: ((URLRequest) -> (Int, Data))?
    private static var storedRequests: [URLRequest] = []

    static var responder: ((URLRequest) -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return storedResponder }
        set { lock.lock(); storedResponder = newValue; lock.unlock() }
    }

    static func recordedRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests
    }

    static func reset() {
        lock.lock()
        storedResponder = nil
        storedRequests = []
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        NightscoutV3StubProtocol.lock.lock()
        NightscoutV3StubProtocol.storedRequests.append(request)
        let responder = NightscoutV3StubProtocol.storedResponder
        NightscoutV3StubProtocol.lock.unlock()

        let (status, data) = responder?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Nightscout "Send history again" (NightscoutBackfill)

/// Numbers in these tests come from `tools/nightscout_backfill_reference.py`, a Python port of `NightscoutBackfill.thin` and of the
/// readings stage of `NightscoutBackfillEngine`: 700 readings a minute apart go out as 300 + 300 + 100 with every reading and as
/// 60 + 60 + 20 at five-minute spacing (every fifth); a second window continues the spacing of the first.
final class NightscoutBackfillTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private let finishDate = Date(timeIntervalSince1970: 1_800_100_000)

    /// Stands in for Core Data and the server: serves readings, records what is sent, fails chosen requests.
    private final class Recorder {
        var sentEntries: [[[String: Any]]] = []
        var calls = 0
        /// 1-based numbers of the `sendEntries` calls that fail
        var failingCalls: Set<Int> = []
        var readingFetches = 0
        var calibrationFetches = 0
        var treatmentCalls = 0
        var treatmentResult = NightscoutBackfillTreatmentResult(sent: 0, succeeded: true)
        /// stop once this many requests were accepted
        var stopAfterSends: Int?
        var saved: [NightscoutBackfillProgress] = []

        func dependencies(readings: [NightscoutBackfillReading] = [], calibrations: [NightscoutBackfillCalibration] = [], interval: TimeInterval, now: Date) -> NightscoutBackfillDependencies {
            NightscoutBackfillDependencies(
                readings: { [self] after, through, limit in
                    readingFetches += 1
                    return Array(readings.filter { $0.timeStamp > after && $0.timeStamp <= through }.prefix(limit))
                },
                calibrations: { [self] _, _ in
                    calibrationFetches += 1
                    return calibrations
                },
                treatments: { [self] _, _ in
                    treatmentCalls += 1
                    return treatmentResult
                },
                sendEntries: { [self] payload in
                    calls += 1
                    if failingCalls.contains(calls) { return false }
                    sentEntries.append(payload)
                    return true
                },
                minimumReadingInterval: interval,
                isStopped: { [self] in
                    guard let limit = stopAfterSends else { return false }
                    return sentEntries.count >= limit
                },
                pause: {},
                save: { [self] progress in saved.append(progress) },
                now: { now }
            )
        }
    }

    private func readings(count: Int, payloadless: Set<Int> = []) -> [NightscoutBackfillReading] {
        (0 ..< count).map { (index: Int) -> NightscoutBackfillReading in
            let payload: [String: Any]? = payloadless.contains(index) ? nil : ["sgv": 100 + index]
            return NightscoutBackfillReading(timeStamp: base.addingTimeInterval(Double(index) * 60), payload: payload)
        }
    }

    private func start(count: Int, includesGlucose: Bool = true) -> NightscoutBackfillProgress {
        NightscoutBackfillProgress.started(destination: "https://ns.example|0", from: base, through: base.addingTimeInterval(Double(count) * 60), includesGlucose: includesGlucose, now: base)
    }

    private func calibrations(count: Int) -> [NightscoutBackfillCalibration] {
        (0 ..< count).map { (index: Int) -> NightscoutBackfillCalibration in
            NightscoutBackfillCalibration(calibration: ["type": "cal", "slope": index], bloodGlucose: ["type": "mbg", "mbg": index])
        }
    }

    // MARK: pure helpers

    func testThinKeepsTheSpacingFromTheLastReadingSent() {
        let stamps: [TimeInterval] = [0, 60, 285, 300, 570, 600, 900]
        let window = stamps.map { NightscoutBackfillReading(timeStamp: Date(timeIntervalSince1970: $0), payload: ["sgv": 100]) }
        let fromStart = NightscoutBackfill.thin(window, after: nil, minimumInterval: 285).map { $0.timeStamp.timeIntervalSince1970 }
        XCTAssertEqual(fromStart, [0, 285, 570, 900])
        let afterEarlierWindow = NightscoutBackfill.thin(window, after: Date(timeIntervalSince1970: -100), minimumInterval: 285).map { $0.timeStamp.timeIntervalSince1970 }
        XCTAssertEqual(afterEarlierWindow, [285, 570, 900])
    }

    func testThinSkipsReadingsThatAreNotThisPhonesAndNeverMeasuresFromThem() {
        let window = [
            NightscoutBackfillReading(timeStamp: Date(timeIntervalSince1970: 0), payload: ["sgv": 100]),
            NightscoutBackfillReading(timeStamp: Date(timeIntervalSince1970: 285), payload: nil),
            NightscoutBackfillReading(timeStamp: Date(timeIntervalSince1970: 300), payload: ["sgv": 101])
        ]
        XCTAssertEqual(NightscoutBackfill.thin(window, after: nil, minimumInterval: 285).map { $0.timeStamp.timeIntervalSince1970 }, [0, 300])
    }

    func testChunksCutInOrderAndKeepTheRemainder() {
        XCTAssertEqual(NightscoutBackfill.chunks(Array(1 ... 7), size: 3), [[1, 2, 3], [4, 5, 6], [7]])
        XCTAssertEqual(NightscoutBackfill.chunks([Int](), size: 3), [])
        XCTAssertEqual(NightscoutBackfill.chunks([1, 2], size: 5), [[1, 2]])
    }

    func testStartDateStaysInsideTheRetentionSpan() {
        let now = base
        XCTAssertEqual(NightscoutBackfill.defaultStart(now: now), now.addingTimeInterval(-86_400))
        XCTAssertEqual(NightscoutBackfill.clampedStart(now.addingTimeInterval(3_600), now: now), now)
        XCTAssertEqual(NightscoutBackfill.clampedStart(now.addingTimeInterval(-86_400), now: now), now.addingTimeInterval(-86_400))
        XCTAssertEqual(NightscoutBackfill.clampedStart(now.addingTimeInterval(-400 * 86_400), now: now), now.addingTimeInterval(-365 * 86_400))
        // the chosen start itself is part of the range
        XCTAssertTrue(base > NightscoutBackfill.initialCursor(from: base))
    }

    func testReadingsFractionOnlyExistsWhileReadingsAreSent() {
        var progress = NightscoutBackfillProgress.started(destination: "site", from: base, through: base.addingTimeInterval(1_000), includesGlucose: true, now: base)
        progress.readingsCursor = base.addingTimeInterval(250)
        XCTAssertEqual(NightscoutBackfill.readingsFraction(progress), 0.25)
        progress.stage = .calibrations
        XCTAssertNil(NightscoutBackfill.readingsFraction(progress))
    }

    func testProgressSurvivesTheStoreAndIsNotBackedUp() {
        let suite = "NightscoutBackfillStoreTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        var progress = start(count: 10)
        progress.readingsSent = 4
        progress.lastReadingSent = base.addingTimeInterval(120)
        NightscoutBackfillStore.save(progress, defaults: defaults)
        XCTAssertEqual(NightscoutBackfillStore.load(defaults: defaults), progress)
        NightscoutBackfillStore.save(nil, defaults: defaults)
        XCTAssertNil(NightscoutBackfillStore.load(defaults: defaults))
        XCTAssertFalse(BackupService.isPortableSetting(NightscoutBackfill.progressKey))
    }

    func testTreatmentPlanSendsThisPhonesOwnTreatmentsOncePerNightscoutRecord() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = core.mainManagedObjectContext
        func stored(_ id: String, minutes: Double, _ type: TreatmentType, eventType: String? = nil) -> TreatmentEntry {
            TreatmentEntry(id: id, date: base.addingTimeInterval(minutes * 60), value: 5, treatmentType: type, nightscoutEventType: eventType, enteredBy: nil, nsManagedObjectContext: context)
        }
        // typed here, never uploaded: goes as a new record
        let fresh = TreatmentEntry(date: base, value: 30, treatmentType: .Carbs, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        // one Nightscout record held as two entries: put once
        let mealInsulin = stored("r1-insulin", minutes: 10, .Insulin)
        let mealCarbs = stored("r1-carbs", minutes: 10, .Carbs)
        // downloaded from Nightscout (a Loop or AAPS record): not ours to replace
        let downloaded = stored("x9-insulin", minutes: 15, .Insulin, eventType: "Meal Bolus")
        // a note keeps every field it has, whether typed here or downloaded
        let note = stored("n1-note", minutes: 20, .Note, eventType: "Note")
        let deleted = stored("d1-carbs", minutes: 25, .Carbs)
        deleted.treatmentdeleted = true
        // ketone and out of range meter readings stay on this phone, as in the regular upload
        let ketones = TreatmentEntry(date: base, value: 1.2, treatmentType: .Ketones, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        let meterHigh = TreatmentEntry(date: base, value: 600, treatmentType: .BgCheck, nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        meterHigh.meterReadingQualifier = "HI"

        let plan = NightscoutBackfill.treatmentPlan([note, deleted, mealCarbs, downloaded, fresh, mealInsulin, ketones, meterHigh])
        XCTAssertEqual(plan.create.count, 1)
        XCTAssertTrue(plan.create.first === fresh)
        XCTAssertEqual(plan.update.map { NightscoutBackfill.remoteIdentifier(of: $0) }, ["r1", "n1"])
        XCTAssertFalse(plan.update.contains { $0 === downloaded || $0 === deleted })
    }

    // MARK: engine

    @MainActor func testEveryReadingGoesOutInWindowsOfThreeHundred() async {
        let recorder = Recorder()
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 700), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 700))
        XCTAssertEqual(result.outcome, .finished)
        XCTAssertEqual(result.stage, .finished)
        XCTAssertEqual(result.finishedAt, finishDate)
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [300, 300, 100])
        XCTAssertEqual(result.readingsSent, 700)
        XCTAssertEqual(result.readingsCursor, base.addingTimeInterval(41_940))
        XCTAssertEqual(result.lastReadingSent, base.addingTimeInterval(41_940))
        XCTAssertEqual(recorder.saved.last, result)
    }

    @MainActor func testFiveMinuteSpacingContinuesAcrossWindows() async {
        let recorder = Recorder()
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 700), interval: 285, now: finishDate))
        let result = await engine.run(start(count: 700))
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [60, 60, 20])
        XCTAssertEqual(result.readingsSent, 140)
        XCTAssertEqual(result.lastReadingSent, base.addingTimeInterval(41_700))
        XCTAssertEqual(result.readingsCursor, base.addingTimeInterval(41_940))
    }

    @MainActor func testAFullLastWindowIsFollowedByOneEmptyFetch() async {
        let recorder = Recorder()
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 300), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 300))
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [300])
        XCTAssertEqual(recorder.readingFetches, 2)
        XCTAssertEqual(result.outcome, .finished)
    }

    @MainActor func testReadingsThatAreNotThisPhonesMoveTheCursorButAreNotSent() async {
        let recorder = Recorder()
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 10, payloadless: [3, 4]), interval: 0, now: finishDate))
        let result = await engine.run(start(count: 10))
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [8])
        XCTAssertEqual(result.readingsSent, 8)
        XCTAssertEqual(result.readingsCursor, base.addingTimeInterval(540))
    }

    @MainActor func testAFailedRequestIsTriedOnceMore() async {
        let recorder = Recorder()
        recorder.failingCalls = [2]
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 700), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 700))
        XCTAssertEqual(result.outcome, .finished)
        XCTAssertEqual(recorder.calls, 4)
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [300, 300, 100])
        XCTAssertEqual(result.readingsSent, 700)
    }

    @MainActor func testTwoFailuresInARowEndTheRunAndALaterRunContinuesFromTheCursor() async {
        let recorder = Recorder()
        recorder.failingCalls = [2, 3]
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 700), interval: 45, now: finishDate))
        let failed = await engine.run(start(count: 700))
        XCTAssertEqual(failed.outcome, .failed)
        XCTAssertEqual(failed.stage, .readings)
        XCTAssertEqual(failed.readingsSent, 300)
        XCTAssertEqual(failed.readingsCursor, base.addingTimeInterval(17_940))
        XCTAssertEqual(failed.lastReadingSent, base.addingTimeInterval(17_940))
        XCTAssertEqual(recorder.calls, 3)
        XCTAssertEqual(recorder.treatmentCalls, 0)

        recorder.failingCalls = []
        let resumed = await engine.run(failed)
        XCTAssertEqual(resumed.outcome, .finished)
        XCTAssertEqual(resumed.readingsSent, 700)
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [300, 300, 100])
        // every reading went out exactly once, in order
        XCTAssertEqual(recorder.sentEntries.flatMap { $0 }.compactMap { $0["sgv"] as? Int }, Array(100 ..< 800))
    }

    @MainActor func testAStopEndsTheRunAfterTheRequestInFlightAndKeepsTheCursor() async {
        let recorder = Recorder()
        recorder.stopAfterSends = 1
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 700), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 700))
        XCTAssertEqual(result.outcome, .stopped)
        XCTAssertEqual(result.readingsSent, 300)
        XCTAssertEqual(result.readingsCursor, base.addingTimeInterval(17_940))
        XCTAssertEqual(recorder.calls, 1)
        XCTAssertEqual(recorder.treatmentCalls, 0)
    }

    @MainActor func testCalibrationsGoOutAsTwoRecordsEachThenTheTreatmentsFollow() async {
        let recorder = Recorder()
        recorder.treatmentResult = NightscoutBackfillTreatmentResult(sent: 7, succeeded: true)
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(calibrations: calibrations(count: 250), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 10))
        XCTAssertEqual(recorder.sentEntries.map { $0.count }, [200, 200, 100])
        XCTAssertEqual(result.calibrationsSent, 250)
        XCTAssertEqual(result.treatmentsSent, 7)
        XCTAssertEqual(recorder.treatmentCalls, 1)
        XCTAssertEqual(result.outcome, .finished)
    }

    @MainActor func testStagesWithoutACursorStartOverOnAContinuedRun() async {
        let recorder = Recorder()
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(calibrations: calibrations(count: 250), interval: 45, now: finishDate))
        var interrupted = start(count: 10)
        interrupted.stage = .calibrations
        interrupted.outcome = .failed
        interrupted.calibrationsSent = 40
        let result = await engine.run(interrupted)
        XCTAssertEqual(result.calibrationsSent, 250)
        XCTAssertEqual(recorder.readingFetches, 0)
    }

    @MainActor func testAFailedTreatmentStageIsRepeatedAndItsCountStartsOver() async {
        let recorder = Recorder()
        recorder.treatmentResult = NightscoutBackfillTreatmentResult(sent: 5, succeeded: false)
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(interval: 45, now: finishDate))
        let failed = await engine.run(start(count: 10))
        XCTAssertEqual(failed.outcome, .failed)
        XCTAssertEqual(failed.stage, .treatments)
        XCTAssertEqual(failed.treatmentsSent, 5)

        recorder.treatmentResult = NightscoutBackfillTreatmentResult(sent: 12, succeeded: true)
        let resumed = await engine.run(failed)
        XCTAssertEqual(resumed.outcome, .finished)
        XCTAssertEqual(resumed.treatmentsSent, 12)
    }

    @MainActor func testWithoutGlucoseUploadOnlyTreatmentsAreSent() async {
        let recorder = Recorder()
        recorder.treatmentResult = NightscoutBackfillTreatmentResult(sent: 3, succeeded: true)
        let engine = NightscoutBackfillEngine(dependencies: recorder.dependencies(readings: readings(count: 10), calibrations: calibrations(count: 2), interval: 45, now: finishDate))
        let result = await engine.run(start(count: 10, includesGlucose: false))
        XCTAssertEqual(result.stage, .finished)
        XCTAssertEqual(result.treatmentsSent, 3)
        XCTAssertEqual(recorder.readingFetches, 0)
        XCTAssertEqual(recorder.calibrationFetches, 0)
        XCTAssertTrue(recorder.sentEntries.isEmpty)
    }

    // MARK: center

    @MainActor func testTheCenterRunsAPersistedRunOnlyWhereNightscoutIsSetUp() async {
        let suite = "NightscoutBackfillCenterTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let center = NightscoutBackfillCenter(defaults: defaults)
        XCTAssertNil(center.progress)
        // no manager attached yet
        center.start(from: base, now: base.addingTimeInterval(1_800))
        XCTAssertFalse(center.isRunning)
        XCTAssertNil(center.progress)

        let recorder = Recorder()
        var availability = NightscoutBackfillAvailability.notConfigured
        center.attach(NightscoutBackfillCenter.Source(
            availability: { availability },
            destination: { "https://ns.example|0" },
            dependencies: { _ in recorder.dependencies(readings: self.readings(count: 30), interval: 45, now: self.finishDate) }
        ))
        center.start(from: base, now: base.addingTimeInterval(1_800))
        XCTAssertFalse(center.isRunning)
        XCTAssertNil(center.progress)

        availability = .ready(includesGlucose: true)
        center.start(from: base, now: base.addingTimeInterval(1_800))
        XCTAssertTrue(center.isRunning)
        await center.waitUntilFinished()
        XCTAssertFalse(center.isRunning)
        XCTAssertEqual(center.progress?.outcome, .finished)
        XCTAssertEqual(center.progress?.readingsSent, 30)
        XCTAssertEqual(NightscoutBackfillStore.load(defaults: defaults), center.progress)
        // a new launch sees the last run
        XCTAssertEqual(NightscoutBackfillCenter(defaults: defaults).progress, center.progress)
    }

    @MainActor func testARunLeftRunningContinuesOnTheSameSiteAndIsStoppedOnAnother() async {
        let suite = "NightscoutBackfillResumeTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        NightscoutBackfillStore.save(start(count: 30), defaults: defaults)

        // another site: the leftover is stopped, nothing is sent
        let elsewhere = NightscoutBackfillCenter(defaults: defaults)
        let unused = Recorder()
        elsewhere.attach(NightscoutBackfillCenter.Source(
            availability: { .ready(includesGlucose: true) },
            destination: { "https://other.example|0" },
            dependencies: { _ in unused.dependencies(readings: self.readings(count: 30), interval: 45, now: self.finishDate) }
        ))
        elsewhere.resumeInterruptedRun()
        XCTAssertFalse(elsewhere.isRunning)
        XCTAssertEqual(elsewhere.progress?.outcome, .stopped)
        XCTAssertEqual(unused.calls, 0)
        XCTAssertFalse(elsewhere.canContinue)

        // the same site: the run continues where it was
        NightscoutBackfillStore.save(start(count: 30), defaults: defaults)
        let same = NightscoutBackfillCenter(defaults: defaults)
        let recorder = Recorder()
        same.attach(NightscoutBackfillCenter.Source(
            availability: { .ready(includesGlucose: true) },
            destination: { "https://ns.example|0" },
            dependencies: { _ in recorder.dependencies(readings: self.readings(count: 30), interval: 45, now: self.finishDate) }
        ))
        same.resumeInterruptedRun()
        XCTAssertTrue(same.isRunning)
        await same.waitUntilFinished()
        XCTAssertEqual(same.progress?.outcome, .finished)
        XCTAssertEqual(same.progress?.readingsSent, 30)
    }
}
