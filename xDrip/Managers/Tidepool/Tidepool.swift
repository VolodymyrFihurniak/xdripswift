//
//  Tidepool.swift
//  xdrip
//
//  Upload of glucose readings, BG checks, insulin boluses and carbs to a Tidepool account
//  (docs/tidepool.md). Modelled on the Tidepool uploader of xDrip+ (jamorham, `tidepool/`
//  package): one continuous data set, `org.tidepool.deduplicator.dataset.delete.origin`, one
//  `origin.id` per datum, `POST /v1/datasets/{id}/data` in batches. JugglucoNG has no counterpart.
//
//  Sign-in is Tidepool's OpenID Connect service (Keycloak realm `tidepool`): authorization code
//  with PKCE in an ASWebAuthenticationSession, access token short lived, offline refresh token
//  kept in the Keychain. The e-mail and password never reach the app.
//
//  iOS differences from xDrip+:
//  - There is no background timer: a sync runs when the app stores a reading (foreground or a
//    Bluetooth background wake), at most once per 15 minutes, and is cut short when iOS ends the
//    background time. The cursor moves after every finished day, so the next run continues.
//  - Treatments are sent as cbg/smbg/bolus/food datums, not as wizard + fake bolus.
//
//  Written without a Swift compiler and never tried against Tidepool.
//

import CoreData
import CryptoKit
import Foundation
import os
import Security
import UIKit
import AuthenticationServices

// MARK: - Texts

/// Localised texts for Tidepool (SettingsViews table, `tidepool.` keys).
enum TidepoolTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("tidepool." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Constants

enum TidepoolEnvironment: String, Codable, CaseIterable {
    case production
    case integration

    var title: String {
        switch self {
        case .production: return TidepoolTexts.text("environmentProduction", "Tidepool")
        case .integration: return TidepoolTexts.text("environmentIntegration", "Tidepool test server")
        }
    }

    var apiBaseURL: URL {
        switch self {
        case .production: return URL(string: "https://api.tidepool.org")!
        case .integration: return URL(string: "https://int-api.tidepool.org")!
        }
    }

    /// The OpenID Connect issuer (xDrip+ `AuthFlowOut`; production endpoints checked against the
    /// issuer's `.well-known/openid-configuration`).
    var issuer: String {
        switch self {
        case .production: return "https://auth.tidepool.org/realms/tidepool"
        case .integration: return "https://auth.integration.tidepool.org/realms/integration"
        }
    }

    var authorizationEndpoint: URL { URL(string: issuer + "/protocol/openid-connect/auth")! }
    var tokenEndpoint: URL { URL(string: issuer + "/protocol/openid-connect/token")! }
    var userInfoEndpoint: URL { URL(string: issuer + "/protocol/openid-connect/userinfo")! }
    var logoutEndpoint: URL { URL(string: issuer + "/protocol/openid-connect/logout")! }
}

enum TidepoolDefaults {
    /// The OAuth client and redirect address xDrip+ has registered with Tidepool (xDrip+ `AuthFlowOut`). The owner chose
    /// to use them (2026-12-07): Tidepool sees the sign-in as xDrip+'s client, although the data set and the request
    /// headers name this app. If Tidepool registers a client of its own, change these two constants; a person can also
    /// type another client id and redirect address under Advanced.
    static let clientId = "xdrip"
    static let redirectURI = "xdrip://callback/tidepool"
    static let scope = "openid offline_access"
    static let deduplicatorName = "org.tidepool.deduplicator.dataset.delete.origin"
    static let deviceTags = ["bgm", "cgm", "insulin-pump"]
    static let manufacturer = "xDrip4iOS"
    /// Tidepool takes at most 1000 datums per request.
    static let batchLimit = 1000
    /// Automatic syncs are at least this far apart (xDrip+ uses 20 minutes).
    static let minimumSyncInterval: TimeInterval = 15 * 60
    /// Readings of the last hours are looked at again, so a sensor that catches up after a gap is not missed.
    static let readingOverlap: TimeInterval = 3 * 3600
    /// A treatment entered late (with a past time) is still found for this long.
    static let treatmentLookback: TimeInterval = 24 * 3600
    static let chunkLength: TimeInterval = 24 * 3600
    static let maxLookback: TimeInterval = 60 * 86_400
    static let defaultBackfillDays = 14
    static let backfillChoices = [1, 7, 14, 30, 60]
    /// Extra requests a run may spend on finding the datums Tidepool refuses.
    static let rejectionSearchBudget = 40
    static let minimumMgdl = 20.0
    static let maximumMgdl = 600.0
    static let maximumBolusUnits = 100.0
    static let maximumCarbsGrams = 1000.0
}

/// What a run sent, for the settings screen and the tests.
struct TidepoolRunResult: Equatable {
    enum Outcome: Equatable {
        case uploaded
        case nothingNew
        case notSignedIn
        case failed(String)
    }

    var outcome: Outcome
    var readings = 0
    var treatments = 0
    /// Datums Tidepool refused one by one (they are skipped, the run goes on).
    var rejected = 0
}

// MARK: - Failures

enum TidepoolFailure: Error, Equatable {
    case notSignedIn
    /// The refresh token is no longer accepted: the person must sign in again.
    case signedOut
    case cancelled
    case unauthorized
    case http(Int, String)
    case network(String)
    case invalid(String)

    var message: String {
        switch self {
        case .notSignedIn:
            return TidepoolTexts.text("failureNotSignedIn", "Not signed in to Tidepool.")
        case .signedOut:
            return TidepoolTexts.text("failureSignedOut", "Tidepool no longer accepts this sign-in. Sign in again.")
        case .cancelled:
            return TidepoolTexts.text("failureCancelled", "Cancelled.")
        case .unauthorized:
            return TidepoolTexts.text("failureUnauthorized", "Tidepool refused the sign-in.")
        case .http(let code, let text):
            return String(format: TidepoolTexts.text("failureHttp", "Tidepool answered %d: %@"), code, text)
        case .network(let text):
            return String(format: TidepoolTexts.text("failureNetwork", "No connection to Tidepool: %@"), text)
        case .invalid(let text):
            return text
        }
    }
}

// MARK: - Time

/// The two time formats of a datum: `time` (UTC, RFC 3339, milliseconds) and `deviceTime` (local, no zone).
final class TidepoolTimeFormatter {
    let timeZone: TimeZone
    private let utcFormatter: DateFormatter
    private let localFormatter: DateFormatter

    init(timeZone: TimeZone) {
        self.timeZone = timeZone
        utcFormatter = DateFormatter()
        utcFormatter.locale = Locale(identifier: "en_US_POSIX")
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        utcFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = timeZone
        localFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    }

    private func wholeSecond(_ date: Date) -> (date: Date, milliseconds: Int) {
        let totalMilliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = totalMilliseconds / 1000
        let rest = Int(totalMilliseconds % 1000)
        return (Date(timeIntervalSince1970: Double(seconds)), rest)
    }

    /// `2023-11-14T22:13:20.500Z`
    func utc(_ date: Date) -> String {
        let parts = wholeSecond(date)
        return utcFormatter.string(from: parts.date) + String(format: ".%03dZ", parts.milliseconds)
    }

    /// `2023-11-14T23:13:20`, in the time zone of the phone
    func local(_ date: Date) -> String {
        localFormatter.string(from: wholeSecond(date).date)
    }

    func offsetMinutes(_ date: Date) -> Int {
        timeZone.secondsFromGMT(for: date) / 60
    }
}

// MARK: - Samples and datums

struct TidepoolReadingSample: Equatable {
    var id: String
    var date: Date
    var mgdl: Double
}

struct TidepoolTreatmentSample: Equatable {
    enum Kind: Equatable {
        case insulin
        case carbs
        case bgCheck
    }

    var id: String
    var date: Date
    var kind: Kind
    var value: Double
}

struct TidepoolDatum {
    enum Kind {
        case reading
        case treatment
    }

    let kind: Kind
    let date: Date
    /// Order of datums with the same time: readings, then BG checks, insulin, carbs.
    let rank: Int
    let payload: [String: Any]
}

/// Builds the datums of the Tidepool data model (https://dev-docs.tidepool.org/docs/device-data/data-types):
/// `cbg` and `smbg` in whole mg/dL, `bolus` (subType normal) in units, `food` with its net carbohydrate in grams.
struct TidepoolDatumBuilder {
    let formatter: TidepoolTimeFormatter
    let deviceId: String

    init(timeZone: TimeZone, deviceId: String) {
        formatter = TidepoolTimeFormatter(timeZone: timeZone)
        self.deviceId = deviceId
    }

    private func base(type: String, date: Date, originId: String) -> [String: Any] {
        [
            "type": type,
            "time": formatter.utc(date),
            "deviceTime": formatter.local(date),
            "timezoneOffset": formatter.offsetMinutes(date),
            "deviceId": deviceId,
            "origin": ["id": originId]
        ]
    }

    func cbg(_ sample: TidepoolReadingSample) -> TidepoolDatum? {
        guard sample.mgdl.isFinite, sample.mgdl >= TidepoolDefaults.minimumMgdl, sample.mgdl <= TidepoolDefaults.maximumMgdl else { return nil }
        let id = sample.id.isEmpty ? "xdrip-cbg-" + String(Int64((sample.date.timeIntervalSince1970 * 1000).rounded())) : sample.id
        var payload = base(type: "cbg", date: sample.date, originId: id)
        payload["units"] = "mg/dL"
        payload["value"] = Int(sample.mgdl.rounded())
        return TidepoolDatum(kind: .reading, date: sample.date, rank: 0, payload: payload)
    }

    func treatment(_ sample: TidepoolTreatmentSample) -> TidepoolDatum? {
        guard sample.value.isFinite, sample.value > 0, !sample.id.isEmpty else { return nil }
        switch sample.kind {
        case .bgCheck:
            guard sample.value >= TidepoolDefaults.minimumMgdl, sample.value <= 1000 else { return nil }
            var payload = base(type: "smbg", date: sample.date, originId: sample.id)
            payload["subType"] = "manual"
            payload["units"] = "mg/dL"
            payload["value"] = Int(sample.value.rounded())
            return TidepoolDatum(kind: .treatment, date: sample.date, rank: 1, payload: payload)
        case .insulin:
            guard sample.value <= TidepoolDefaults.maximumBolusUnits else { return nil }
            var payload = base(type: "bolus", date: sample.date, originId: sample.id)
            payload["subType"] = "normal"
            payload["normal"] = (sample.value * 1000).rounded() / 1000
            return TidepoolDatum(kind: .treatment, date: sample.date, rank: 2, payload: payload)
        case .carbs:
            guard sample.value <= TidepoolDefaults.maximumCarbsGrams else { return nil }
            var payload = base(type: "food", date: sample.date, originId: sample.id)
            let carbohydrate: [String: Any] = ["net": (sample.value * 10).rounded() / 10, "units": "grams"]
            payload["nutrition"] = ["carbohydrate": carbohydrate]
            return TidepoolDatum(kind: .treatment, date: sample.date, rank: 3, payload: payload)
        }
    }

    /// Every datum that can be sent, oldest first, and how many samples were left out.
    func datums(readings: [TidepoolReadingSample], treatments: [TidepoolTreatmentSample]) -> (datums: [TidepoolDatum], skipped: Int) {
        var result: [TidepoolDatum] = []
        var skipped = 0
        for sample in readings {
            if let datum = cbg(sample) { result.append(datum) } else { skipped += 1 }
        }
        for sample in treatments {
            if let datum = treatment(sample) { result.append(datum) } else { skipped += 1 }
        }
        result.sort { ($0.date, $0.rank) < ($1.date, $1.rank) }
        return (result, skipped)
    }
}

enum TidepoolBatcher {
    static func batches(_ datums: [TidepoolDatum], limit: Int = TidepoolDefaults.batchLimit) -> [[TidepoolDatum]] {
        guard limit > 0, !datums.isEmpty else { return [] }
        var result: [[TidepoolDatum]] = []
        var index = 0
        while index < datums.count {
            let end = min(index + limit, datums.count)
            result.append(Array(datums[index..<end]))
            index = end
        }
        return result
    }
}

// MARK: - Bodies

/// App name and version Tidepool records with the data set (`client`) and sends in headers.
struct TidepoolClientInfo: Equatable {
    var name: String
    var version: String

    static var current: TidepoolClientInfo {
        TidepoolClientInfo(name: Bundle.main.bundleIdentifier ?? "org.xdrip4ios",
                           version: TidepoolVersion.semantic(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String))
    }
}

enum TidepoolVersion {
    /// Tidepool wants a semantic version: `7.2` becomes `7.2.0`, anything else `0.1.0`.
    static func semantic(_ raw: String?) -> String {
        guard let raw = raw,
              let expression = try? NSRegularExpression(pattern: "^(\\d+)(?:\\.(\\d+))?(?:\\.(\\d+))?"),
              let match = expression.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) else { return "0.1.0" }
        var numbers: [String] = []
        for index in 1...3 {
            let range = match.range(at: index)
            if range.location != NSNotFound, let swiftRange = Range(range, in: raw) {
                numbers.append(String(raw[swiftRange]))
            } else {
                numbers.append("0")
            }
        }
        return numbers.joined(separator: ".")
    }
}

enum TidepoolEncoding {
    /// The JSON array `POST /v1/datasets/{id}/data` takes.
    static func body(_ datums: [TidepoolDatum]) -> Data {
        let objects = datums.map { $0.payload }
        return (try? JSONSerialization.data(withJSONObject: objects, options: [.sortedKeys])) ?? Data("[]".utf8)
    }

    static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The body that opens the continuous data set (xDrip+ `MOpenDatasetRequest`).
    static func datasetBody(clientInfo: TidepoolClientInfo, deviceId: String, formatter: TidepoolTimeFormatter, now: Date) -> Data {
        json([
            "type": "upload",
            "dataSetType": "continuous",
            "client": ["name": clientInfo.name, "version": clientInfo.version],
            "deduplicator": ["name": TidepoolDefaults.deduplicatorName],
            "deviceId": deviceId,
            "deviceManufacturers": [TidepoolDefaults.manufacturer],
            "deviceModel": TidepoolDefaults.manufacturer,
            "deviceTags": TidepoolDefaults.deviceTags,
            "time": formatter.utc(now),
            "computerTime": formatter.local(now),
            "timeProcessing": "none",
            "timezone": formatter.timeZone.identifier,
            "timezoneOffset": formatter.offsetMinutes(now),
            "version": clientInfo.version
        ])
    }
}

// MARK: - Which readings a run looks at

enum TidepoolWindow {
    /// Where a run starts: three hours before the cursor, or the backfill period when nothing was sent yet.
    static func start(cursor: Date?, now: Date, backfillDays: Int) -> Date {
        let earliest = now.addingTimeInterval(-TidepoolDefaults.maxLookback)
        if let cursor = cursor {
            let usable = min(cursor, now)
            return max(usable.addingTimeInterval(-TidepoolDefaults.readingOverlap), earliest)
        }
        return max(now.addingTimeInterval(-Double(backfillDays) * 86_400), earliest)
    }

    /// Day-long pieces from `start` to `end`: a piece is fetched, sent and then the cursor moves.
    static func chunks(start: Date, end: Date, length: TimeInterval = TidepoolDefaults.chunkLength) -> [(from: Date, to: Date)] {
        guard length > 0, start < end else { return [] }
        var result: [(from: Date, to: Date)] = []
        var from = start
        while from < end {
            let to = min(from.addingTimeInterval(length), end)
            result.append((from, to))
            from = to
        }
        return result
    }

    static func owner(environment: TidepoolEnvironment, userId: String, clientName: String) -> String {
        environment.rawValue + "|" + userId + "|" + clientName
    }
}

enum TidepoolOrigin {
    /// A stable id for a treatment: the same entry keeps it when Nightscout gives it its own id later, and an
    /// edited entry replaces the datum sent before (the data set removes an older datum with the same origin id).
    static func treatmentId(objectURI: String) -> String {
        let digest = SHA256.hash(data: Data(("treatment|" + objectURI).utf8))
        return "xdrip-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Sign-in maths

enum TidepoolPKCE {
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// RFC 7636, method S256.
    static func challenge(forVerifier verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func randomToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        if SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) != errSecSuccess {
            bytes = Array((0..<byteCount).map { _ in UInt8.random(in: 0...255) })
        }
        return base64URL(Data(bytes))
    }
}

enum TidepoolForm {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func encode(_ pairs: [(String, String)]) -> String {
        pairs.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&")
    }
}

enum TidepoolAuthorization {
    static func url(environment: TidepoolEnvironment, clientId: String, redirectURI: String, state: String, challenge: String,
                    loginHint: String?, forceLogin: Bool) -> URL? {
        var pairs: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", clientId),
            ("redirect_uri", redirectURI),
            ("scope", TidepoolDefaults.scope),
            ("state", state),
            ("code_challenge", challenge),
            ("code_challenge_method", "S256")
        ]
        if let hint = loginHint, !hint.isEmpty { pairs.append(("login_hint", hint)) }
        if forceLogin { pairs.append(("prompt", "login")) }
        return URL(string: environment.authorizationEndpoint.absoluteString + "?" + TidepoolForm.encode(pairs))
    }
}

enum TidepoolCallback {
    enum Result: Equatable {
        case code(String)
        case error(String)
    }

    /// The code in the address the browser came back with, after checking `state`.
    static func parse(_ url: URL, expectedState: String) -> Result {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            return .error(value("error_description") ?? error)
        }
        guard value("state") == expectedState else {
            return .error(TidepoolTexts.text("failureState", "The sign-in answer did not match the request."))
        }
        guard let code = value("code"), !code.isEmpty else {
            return .error(TidepoolTexts.text("failureNoCode", "Tidepool did not send a sign-in code."))
        }
        return .code(code)
    }
}

enum TidepoolJWT {
    static func base64URLDecode(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }

    static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let data = base64URLDecode(String(parts[1])) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func subject(_ token: String) -> String? {
        guard let subject = claims(token)?["sub"] as? String, !subject.isEmpty else { return nil }
        return subject
    }
}

// MARK: - Sign-in state

struct TidepoolTokens: Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

enum TidepoolTokenParser {
    static func tokens(from data: Data, now: Date, fallbackRefreshToken: String?) -> TidepoolTokens? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty else { return nil }
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue ?? 60
        var refresh = fallbackRefreshToken
        if let newRefresh = object["refresh_token"] as? String, !newRefresh.isEmpty { refresh = newRefresh }
        return TidepoolTokens(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(max(lifetime, 1)))
    }

    static func errorCode(from data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }
}

/// What the Keychain holds: the tokens and whom they belong to.
struct TidepoolSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var accessExpiresAt: Date
    var userId: String
    var email: String?
    var environment: TidepoolEnvironment
    var clientId: String

    func isAccessTokenFresh(now: Date, margin: TimeInterval = 30) -> Bool {
        accessExpiresAt.timeIntervalSince(now) > margin
    }
}

protocol TidepoolSessionStoring: AnyObject {
    func load() -> TidepoolSession?
    @discardableResult func save(_ session: TidepoolSession) -> Bool
    func delete()
}

/// One generic-password Keychain item, after first unlock and this device only, so a Bluetooth wake with the
/// phone locked can still upload.
final class TidepoolKeychainSessionStore: TidepoolSessionStoring {
    private let service: String
    private let account = "session"

    init(service: String = ConstantsHomeView.applicationName + ".tidepool") {
        self.service = service
    }

    func load() -> TidepoolSession? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TidepoolSession.self, from: data)
    }

    @discardableResult
    func save(_ session: TidepoolSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery()
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }
}

/// Keeps the session in memory only, for tests.
final class TidepoolMemorySessionStore: TidepoolSessionStoring {
    private let lock = NSLock()
    private var session: TidepoolSession?

    func load() -> TidepoolSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    @discardableResult
    func save(_ session: TidepoolSession) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        self.session = session
        return true
    }

    func delete() {
        lock.lock()
        defer { lock.unlock() }
        session = nil
    }
}

// MARK: - Settings and state

struct TidepoolSettings: Equatable {
    var enabled = false
    var uploadTreatments = true
    var environment: TidepoolEnvironment = .production
    /// Empty means the app's own client.
    var clientId = ""
    var redirectURI = ""
    var backfillDays = TidepoolDefaults.defaultBackfillDays

    var effectiveClientId: String {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? TidepoolDefaults.clientId : trimmed
    }

    var effectiveRedirectURI: String {
        let trimmed = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? TidepoolDefaults.redirectURI : trimmed
    }

    /// The scheme the web sign-in waits for.
    var callbackScheme: String? {
        guard let scheme = URL(string: effectiveRedirectURI)?.scheme, !scheme.isEmpty else { return nil }
        return scheme
    }
}

/// What the uploads have done. One JSON value in UserDefaults, excluded from backups.
struct TidepoolState: Codable, Equatable {
    /// Environment, user and client the data set and the cursor belong to.
    var owner: String?
    var datasetId: String?
    /// Readings up to this time were sent.
    var cursor: Date?
    var lastAttemptAt: Date?
    var lastSuccessAt: Date?
    var lastError: String?
    var uploadedCount = 0
    var rejectedCount = 0
    var lastRejection: String?
}

/// The settings, the state and the session. Safe to use from any thread.
final class TidepoolStore {
    static let shared = TidepoolStore()
    static let stateKey = "tidepoolState"
    static let deviceIdKey = "tidepoolDeviceId"
    private static let enabledKey = "tidepoolUploadEnabled"
    private static let treatmentsKey = "tidepoolUploadTreatments"
    private static let environmentKey = "tidepoolEnvironment"
    private static let clientIdKey = "tidepoolClientId"
    private static let redirectKey = "tidepoolRedirectURI"
    private static let backfillKey = "tidepoolBackfillDays"
    private static let emailKey = "tidepoolLastEmail"

    private let defaults: UserDefaults
    private let sessionStore: TidepoolSessionStoring
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, sessionStore: TidepoolSessionStoring = TidepoolKeychainSessionStore()) {
        self.defaults = defaults
        self.sessionStore = sessionStore
    }

    var settings: TidepoolSettings {
        get {
            var result = TidepoolSettings()
            result.enabled = defaults.bool(forKey: TidepoolStore.enabledKey)
            result.uploadTreatments = defaults.object(forKey: TidepoolStore.treatmentsKey) as? Bool ?? true
            if let raw = defaults.string(forKey: TidepoolStore.environmentKey), let environment = TidepoolEnvironment(rawValue: raw) {
                result.environment = environment
            }
            result.clientId = defaults.string(forKey: TidepoolStore.clientIdKey) ?? ""
            result.redirectURI = defaults.string(forKey: TidepoolStore.redirectKey) ?? ""
            let days = defaults.integer(forKey: TidepoolStore.backfillKey)
            result.backfillDays = TidepoolDefaults.backfillChoices.contains(days) ? days : TidepoolDefaults.defaultBackfillDays
            return result
        }
        set {
            defaults.set(newValue.enabled, forKey: TidepoolStore.enabledKey)
            defaults.set(newValue.uploadTreatments, forKey: TidepoolStore.treatmentsKey)
            defaults.set(newValue.environment.rawValue, forKey: TidepoolStore.environmentKey)
            defaults.set(newValue.clientId, forKey: TidepoolStore.clientIdKey)
            defaults.set(newValue.redirectURI, forKey: TidepoolStore.redirectKey)
            defaults.set(newValue.backfillDays, forKey: TidepoolStore.backfillKey)
        }
    }

    var state: TidepoolState {
        get {
            lock.lock()
            defer { lock.unlock() }
            return readState()
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            writeState(newValue)
        }
    }

    func updateState(_ change: (inout TidepoolState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var current = readState()
        change(&current)
        writeState(current)
    }

    private func readState() -> TidepoolState {
        guard let data = defaults.data(forKey: TidepoolStore.stateKey),
              let decoded = try? JSONDecoder().decode(TidepoolState.self, from: data) else { return TidepoolState() }
        return decoded
    }

    private func writeState(_ value: TidepoolState) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: TidepoolStore.stateKey)
        }
    }

    var session: TidepoolSession? { sessionStore.load() }

    @discardableResult
    func saveSession(_ session: TidepoolSession) -> Bool {
        if let email = session.email { defaults.set(email, forKey: TidepoolStore.emailKey) }
        return sessionStore.save(session)
    }

    func clearSession() {
        sessionStore.delete()
    }

    /// Forgets the account and everything learnt about its data set.
    func signOut() {
        sessionStore.delete()
        defaults.removeObject(forKey: TidepoolStore.stateKey)
    }

    var lastEmail: String? { defaults.string(forKey: TidepoolStore.emailKey) }

    /// Names this phone as the device of the data set: `xDrip4iOS-` and eight random characters, kept for good.
    var deviceId: String {
        if let existing = defaults.string(forKey: TidepoolStore.deviceIdKey), !existing.isEmpty { return existing }
        let created = "xDrip4iOS-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        defaults.set(created, forKey: TidepoolStore.deviceIdKey)
        return created
    }
}

// MARK: - Requests

enum TidepoolRequests {
    private static func tokenRequest(environment: TidepoolEnvironment, pairs: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: environment.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(TidepoolForm.encode(pairs).utf8)
        return request
    }

    static func codeExchange(environment: TidepoolEnvironment, clientId: String, redirectURI: String, code: String, verifier: String) -> URLRequest {
        tokenRequest(environment: environment, pairs: [
            ("grant_type", "authorization_code"),
            ("client_id", clientId),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("code_verifier", verifier)
        ])
    }

    static func refresh(environment: TidepoolEnvironment, clientId: String, refreshToken: String) -> URLRequest {
        tokenRequest(environment: environment, pairs: [
            ("grant_type", "refresh_token"),
            ("client_id", clientId),
            ("refresh_token", refreshToken)
        ])
    }

    /// Ends the session at Tidepool (Keycloak's logout endpoint takes the refresh token).
    static func logout(environment: TidepoolEnvironment, clientId: String, refreshToken: String) -> URLRequest {
        var request = URLRequest(url: environment.logoutEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(TidepoolForm.encode([("client_id", clientId), ("refresh_token", refreshToken)]).utf8)
        return request
    }

    static func userInfo(environment: TidepoolEnvironment, accessToken: String) -> URLRequest {
        var request = URLRequest(url: environment.userInfoEndpoint)
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// A call to the Tidepool platform. Like xDrip+, the access token goes in `X-Tidepool-Session-Token`.
    static func api(environment: TidepoolEnvironment, method: String, path: String, query: [(String, String)] = [], token: String,
                    clientInfo: TidepoolClientInfo, body: Data? = nil) -> URLRequest? {
        var text = environment.apiBaseURL.absoluteString + path
        if !query.isEmpty { text += "?" + TidepoolForm.encode(query) }
        guard let url = URL(string: text) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(token, forHTTPHeaderField: "X-Tidepool-Session-Token")
        request.setValue(clientInfo.name, forHTTPHeaderField: "X-Tidepool-Client-Name")
        request.setValue(clientInfo.version, forHTTPHeaderField: "X-Tidepool-Client-Version")
        request.setValue("xDrip4iOS " + clientInfo.version, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    static func listDatasetsPath(userId: String) -> String { "/v1/users/" + TidepoolForm.escape(userId) + "/data_sets" }
    static func uploadPath(datasetId: String) -> String { "/v1/datasets/" + TidepoolForm.escape(datasetId) + "/data" }
}

// MARK: - Responses

enum TidepoolResponseParser {
    private static func field(_ name: String, in dictionary: [String: Any]) -> Any? {
        if let value = dictionary[name] { return value }
        if let inner = dictionary["data"] as? [String: Any] { return inner[name] }
        return nil
    }

    /// The id of a data set in an answer: Tidepool puts it in `data`, xDrip+ also reads it from the root.
    static func datasetId(in object: Any) -> String? {
        guard let dictionary = object as? [String: Any] else { return nil }
        for name in ["uploadId", "id"] {
            if let value = field(name, in: dictionary) as? String, !value.isEmpty { return value }
        }
        return nil
    }

    static func createdDatasetId(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return datasetId(in: object)
    }

    /// The first open continuous data set in the list `GET /v1/users/{id}/data_sets` answers (a plain list or
    /// `{"data": [...]}`).
    static func openContinuousDatasetId(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var list: [Any] = []
        if let array = object as? [Any] {
            list = array
        } else if let dictionary = object as? [String: Any], let array = dictionary["data"] as? [Any] {
            list = array
        }
        for item in list {
            guard let dictionary = item as? [String: Any] else { continue }
            if let type = field("dataSetType", in: dictionary) as? String, type != "continuous" { continue }
            if let state = field("dataState", in: dictionary) as? String, state == "closed" { continue }
            if let id = datasetId(in: dictionary) { return id }
        }
        return nil
    }

    /// A short text for the person: Tidepool's own error detail, with the place it points at, else the HTTP status.
    static func errorText(from data: Data, status: Int) -> String {
        var found: String?
        if let object = try? JSONSerialization.jsonObject(with: data) { found = firstText(in: object) }
        let trimmed = (found ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: status) : String(trimmed.prefix(200))
    }

    private static func firstText(in object: Any) -> String? {
        guard let dictionary = object as? [String: Any] else { return nil }
        if let errors = dictionary["errors"] as? [Any] {
            for error in errors {
                if let text = firstText(in: error) { return text }
            }
        }
        let pointer = (dictionary["source"] as? [String: Any])?["pointer"] as? String
        for key in ["detail", "title", "error_description", "reason", "message", "error"] {
            if let value = dictionary[key] as? String, !value.isEmpty {
                if let pointer = pointer { return value + " (" + pointer + ")" }
                return value
            }
        }
        return nil
    }
}

// MARK: - Transport and client

protocol TidepoolTransport {
    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data)
}

struct TidepoolURLSessionTransport: TidepoolTransport {
    private let session: URLSession

    init(session: URLSession = TidepoolURLSessionTransport.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        let (data, response) = try await session.data(for: request)
        return (statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// Talks to Tidepool. Every call either returns or throws a `TidepoolFailure`.
final class TidepoolClient {
    private let transport: TidepoolTransport

    init(transport: TidepoolTransport = TidepoolURLSessionTransport()) {
        self.transport = transport
    }

    private func perform(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw TidepoolFailure.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw TidepoolFailure.cancelled
        } catch {
            throw TidepoolFailure.network(error.localizedDescription)
        }
    }

    private func isSuccess(_ status: Int) -> Bool { (200..<300).contains(status) }

    func exchange(code: String, verifier: String, environment: TidepoolEnvironment, clientId: String, redirectURI: String,
                  now: Date) async throws -> TidepoolTokens {
        let answer = try await perform(TidepoolRequests.codeExchange(environment: environment, clientId: clientId, redirectURI: redirectURI,
                                                                     code: code, verifier: verifier))
        guard isSuccess(answer.statusCode) else {
            throw TidepoolFailure.http(answer.statusCode, TidepoolResponseParser.errorText(from: answer.body, status: answer.statusCode))
        }
        guard let tokens = TidepoolTokenParser.tokens(from: answer.body, now: now, fallbackRefreshToken: nil) else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureNoToken", "Tidepool did not send a token."))
        }
        return tokens
    }

    func refresh(environment: TidepoolEnvironment, clientId: String, refreshToken: String, now: Date) async throws -> TidepoolTokens {
        let answer = try await perform(TidepoolRequests.refresh(environment: environment, clientId: clientId, refreshToken: refreshToken))
        if !isSuccess(answer.statusCode) {
            if (answer.statusCode == 400 || answer.statusCode == 401), TidepoolTokenParser.errorCode(from: answer.body) == "invalid_grant" {
                throw TidepoolFailure.signedOut
            }
            throw TidepoolFailure.http(answer.statusCode, TidepoolResponseParser.errorText(from: answer.body, status: answer.statusCode))
        }
        guard let tokens = TidepoolTokenParser.tokens(from: answer.body, now: now, fallbackRefreshToken: refreshToken) else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureNoToken", "Tidepool did not send a token."))
        }
        return tokens
    }

    /// The account the token belongs to: Tidepool's user id is the OpenID `sub` (xDrip+ `AuthFlowIn`).
    func userInfo(environment: TidepoolEnvironment, accessToken: String) async throws -> (subject: String?, email: String?) {
        let answer = try await perform(TidepoolRequests.userInfo(environment: environment, accessToken: accessToken))
        guard isSuccess(answer.statusCode) else {
            throw TidepoolFailure.http(answer.statusCode, TidepoolResponseParser.errorText(from: answer.body, status: answer.statusCode))
        }
        let object = (try? JSONSerialization.jsonObject(with: answer.body)) as? [String: Any]
        return (object?["sub"] as? String, object?["email"] as? String)
    }

    /// Best effort: tells Tidepool to end the session. A failure changes nothing.
    func logout(environment: TidepoolEnvironment, clientId: String, refreshToken: String) async {
        _ = try? await transport.send(TidepoolRequests.logout(environment: environment, clientId: clientId, refreshToken: refreshToken))
    }

    private func platform(_ request: URLRequest?) async throws -> (statusCode: Int, body: Data) {
        guard let request = request else { throw TidepoolFailure.invalid("Invalid request") }
        let answer = try await perform(request)
        if answer.statusCode == 401 { throw TidepoolFailure.unauthorized }
        guard isSuccess(answer.statusCode) else {
            throw TidepoolFailure.http(answer.statusCode, TidepoolResponseParser.errorText(from: answer.body, status: answer.statusCode))
        }
        return answer
    }

    func findContinuousDataset(environment: TidepoolEnvironment, userId: String, token: String, clientInfo: TidepoolClientInfo) async throws -> String? {
        let request = TidepoolRequests.api(environment: environment, method: "GET", path: TidepoolRequests.listDatasetsPath(userId: userId),
                                           query: [("client.name", clientInfo.name), ("size", "10")], token: token, clientInfo: clientInfo)
        let answer = try await platform(request)
        return TidepoolResponseParser.openContinuousDatasetId(from: answer.body)
    }

    func createDataset(environment: TidepoolEnvironment, userId: String, token: String, clientInfo: TidepoolClientInfo, body: Data) async throws -> String {
        let request = TidepoolRequests.api(environment: environment, method: "POST", path: TidepoolRequests.listDatasetsPath(userId: userId),
                                           token: token, clientInfo: clientInfo, body: body)
        let answer = try await platform(request)
        guard let id = TidepoolResponseParser.createdDatasetId(from: answer.body) else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureNoDataset", "Tidepool did not send a data set."))
        }
        return id
    }

    func uploadData(environment: TidepoolEnvironment, datasetId: String, token: String, clientInfo: TidepoolClientInfo, body: Data) async throws {
        let request = TidepoolRequests.api(environment: environment, method: "POST", path: TidepoolRequests.uploadPath(datasetId: datasetId),
                                           token: token, clientInfo: clientInfo, body: body)
        _ = try await platform(request)
    }
}

/// Hands out an access token that is still valid, refreshing it with the refresh token when it is about to end.
@MainActor final class TidepoolAuthenticator {
    private let store: TidepoolStore
    private let client: TidepoolClient
    private let clock: () -> Date

    init(store: TidepoolStore, client: TidepoolClient, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.client = client
        self.clock = clock
    }

    func accessToken(forceRefresh: Bool) async throws -> String {
        guard var session = store.session else { throw TidepoolFailure.notSignedIn }
        let now = clock()
        if !forceRefresh && session.isAccessTokenFresh(now: now) { return session.accessToken }
        guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
            store.clearSession()
            throw TidepoolFailure.signedOut
        }
        do {
            let tokens = try await client.refresh(environment: session.environment, clientId: session.clientId, refreshToken: refreshToken, now: now)
            session.accessToken = tokens.accessToken
            session.refreshToken = tokens.refreshToken ?? refreshToken
            session.accessExpiresAt = tokens.expiresAt
            store.saveSession(session)
            return session.accessToken
        } catch TidepoolFailure.signedOut {
            store.clearSession()
            throw TidepoolFailure.signedOut
        }
    }
}

// MARK: - Data source

/// Where the sync reads what to send. `readings` gives the readings with `after < time <= until`, `treatments` the
/// BG checks, insulin and carbs in the same range.
@MainActor protocol TidepoolDataSource: AnyObject {
    func readings(after: Date, until: Date) -> [TidepoolReadingSample]
    func treatments(after: Date, until: Date) -> [TidepoolTreatmentSample]
}

@MainActor final class TidepoolCoreDataSource: TidepoolDataSource {
    private let coreDataManager: CoreDataManager
    private let bgReadingsAccessor: BgReadingsAccessor
    private let treatmentEntryAccessor: TreatmentEntryAccessor

    init(coreDataManager: CoreDataManager, bgReadingsAccessor: BgReadingsAccessor) {
        self.coreDataManager = coreDataManager
        self.bgReadingsAccessor = bgReadingsAccessor
        treatmentEntryAccessor = TreatmentEntryAccessor(coreDataManager: coreDataManager)
    }

    func readings(after: Date, until: Date) -> [TidepoolReadingSample] {
        let context = coreDataManager.mainManagedObjectContext
        // the accessor's bounds are exclusive on both sides
        let found = bgReadingsAccessor.getBgReadings(from: after, to: until.addingTimeInterval(0.001), on: context)
        return found.map { TidepoolReadingSample(id: $0.id, date: $0.timeStamp, mgdl: $0.historicalValue) }
    }

    func treatments(after: Date, until: Date) -> [TidepoolTreatmentSample] {
        let context = coreDataManager.mainManagedObjectContext
        let entries = treatmentEntryAccessor.getTreatments(fromDate: after, toDate: until, on: context)
        var result: [TidepoolTreatmentSample] = []
        for entry in entries {
            // A qualified meter reading (HI, LO) is not a glucose value.
            guard !entry.treatmentdeleted, entry.date > after, !entry.objectID.isTemporaryID, entry.meterReadingQualifier == nil else { continue }
            let kind: TidepoolTreatmentSample.Kind
            switch entry.treatmentType {
            case .Insulin: kind = .insulin
            case .Carbs: kind = .carbs
            case .BgCheck: kind = .bgCheck
            default: continue
            }
            result.append(TidepoolTreatmentSample(id: TidepoolOrigin.treatmentId(objectURI: entry.objectID.uriRepresentation().absoluteString),
                                                  date: entry.date, kind: kind, value: entry.value))
        }
        return result
    }
}

// MARK: - Sync

/// Sends what is new, day by day, and moves the cursor after each day that went through.
@MainActor final class TidepoolSyncEngine {
    /// What one run has done so far (a class, so the recursive upload can add to it).
    private final class Run {
        var datasetId: String
        var readings = 0
        var treatments = 0
        var rejected = 0
        var lastRejection: String?
        var budget = TidepoolDefaults.rejectionSearchBudget

        init(datasetId: String) { self.datasetId = datasetId }
    }

    private let store: TidepoolStore
    private let client: TidepoolClient
    private let authenticator: TidepoolAuthenticator
    private let source: TidepoolDataSource
    private let clientInfo: TidepoolClientInfo
    private let timeZone: () -> TimeZone
    private let clock: () -> Date

    init(store: TidepoolStore, client: TidepoolClient, source: TidepoolDataSource, clientInfo: TidepoolClientInfo = .current,
         timeZone: @escaping () -> TimeZone = { TimeZone.current }, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.client = client
        self.authenticator = TidepoolAuthenticator(store: store, client: client, clock: clock)
        self.source = source
        self.clientInfo = clientInfo
        self.timeZone = timeZone
        self.clock = clock
    }

    func run() async -> TidepoolRunResult {
        guard let session = store.session else { return TidepoolRunResult(outcome: .notSignedIn) }
        let settings = store.settings
        let now = clock()
        let owner = TidepoolWindow.owner(environment: session.environment, userId: session.userId, clientName: clientInfo.name)
        store.updateState { state in
            if state.owner != owner {
                state = TidepoolState()
                state.owner = owner
            }
            state.lastAttemptAt = now
        }
        let builder = TidepoolDatumBuilder(timeZone: timeZone(), deviceId: store.deviceId)
        var run: Run?
        do {
            let datasetId = try await ensureDataset(session: session, builder: builder, now: now)
            let current = Run(datasetId: datasetId)
            run = current
            let hadCursor = store.state.cursor != nil
            let start = TidepoolWindow.start(cursor: store.state.cursor, now: now, backfillDays: settings.backfillDays)
            var isFirst = true
            for chunk in TidepoolWindow.chunks(start: start, end: now) {
                try Task.checkCancellation()
                let readings = source.readings(after: chunk.from, until: chunk.to)
                var treatments: [TidepoolTreatmentSample] = []
                if settings.uploadTreatments {
                    let from = (isFirst && hadCursor) ? chunk.from.addingTimeInterval(-TidepoolDefaults.treatmentLookback) : chunk.from
                    treatments = source.treatments(after: from, until: chunk.to)
                }
                let built = builder.datums(readings: readings, treatments: treatments)
                for batch in TidepoolBatcher.batches(built.datums) {
                    try await upload(batch, session: session, run: current, builder: builder)
                }
                store.updateState { $0.cursor = chunk.to }
                isFirst = false
            }
            return finish(run: current, error: nil, now: now)
        } catch is CancellationError {
            return finish(run: run, error: .cancelled, now: now)
        } catch let failure as TidepoolFailure {
            return finish(run: run, error: failure, now: now)
        } catch {
            return finish(run: run, error: .network(error.localizedDescription), now: now)
        }
    }

    private func finish(run: Run?, error: TidepoolFailure?, now: Date) -> TidepoolRunResult {
        let readings = run?.readings ?? 0
        let treatments = run?.treatments ?? 0
        let rejected = run?.rejected ?? 0
        store.updateState { state in
            state.uploadedCount += readings + treatments
            state.rejectedCount += rejected
            if let rejection = run?.lastRejection { state.lastRejection = rejection }
            if let error = error {
                state.lastError = error.message
            } else {
                state.lastError = nil
                state.lastSuccessAt = now
            }
        }
        var result = TidepoolRunResult(outcome: .nothingNew)
        result.readings = readings
        result.treatments = treatments
        result.rejected = rejected
        if let error = error {
            result.outcome = error == .notSignedIn || error == .signedOut ? .notSignedIn : .failed(error.message)
        } else if readings + treatments + rejected > 0 {
            result.outcome = .uploaded
        }
        return result
    }

    /// Runs a call with a valid access token; when Tidepool answers 401 the token is refreshed and the call made once more.
    private func withToken<T>(_ operation: (String) async throws -> T) async throws -> T {
        let token = try await authenticator.accessToken(forceRefresh: false)
        do {
            return try await operation(token)
        } catch TidepoolFailure.unauthorized {
            let fresh = try await authenticator.accessToken(forceRefresh: true)
            return try await operation(fresh)
        }
    }

    private func ensureDataset(session: TidepoolSession, builder: TidepoolDatumBuilder, now: Date) async throws -> String {
        if let known = store.state.datasetId, !known.isEmpty { return known }
        let existing = try await withToken { token in
            try await client.findContinuousDataset(environment: session.environment, userId: session.userId, token: token, clientInfo: clientInfo)
        }
        if let existing = existing {
            store.updateState { $0.datasetId = existing }
            return existing
        }
        return try await createDataset(session: session, builder: builder, now: now)
    }

    private func createDataset(session: TidepoolSession, builder: TidepoolDatumBuilder, now: Date) async throws -> String {
        let body = TidepoolEncoding.datasetBody(clientInfo: clientInfo, deviceId: builder.deviceId, formatter: builder.formatter, now: now)
        let created = try await withToken { token in
            try await client.createDataset(environment: session.environment, userId: session.userId, token: token, clientInfo: clientInfo, body: body)
        }
        store.updateState { $0.datasetId = created }
        return created
    }

    /// Sends one batch. A batch Tidepool refuses with 400 is halved until the datum it dislikes is alone; that datum is
    /// skipped (and counted), the rest goes through.
    private func upload(_ batch: [TidepoolDatum], session: TidepoolSession, run: Run, builder: TidepoolDatumBuilder) async throws {
        let body = TidepoolEncoding.body(batch)
        do {
            try await post(body, session: session, run: run, builder: builder)
            run.readings += batch.filter { $0.kind == .reading }.count
            run.treatments += batch.filter { $0.kind == .treatment }.count
        } catch let failure as TidepoolFailure {
            guard case .http(let status, let message) = failure, status == 400 || status == 413 || status == 422 else { throw failure }
            if batch.count == 1 {
                run.rejected += 1
                run.lastRejection = message
                return
            }
            guard run.budget > 0 else { throw failure }
            run.budget -= 1
            let middle = batch.count / 2
            try await upload(Array(batch[..<middle]), session: session, run: run, builder: builder)
            try await upload(Array(batch[middle...]), session: session, run: run, builder: builder)
        }
    }

    private func post(_ body: Data, session: TidepoolSession, run: Run, builder: TidepoolDatumBuilder) async throws {
        var recreated = false
        while true {
            do {
                try await withToken { token in
                    try await client.uploadData(environment: session.environment, datasetId: run.datasetId, token: token, clientInfo: clientInfo, body: body)
                }
                return
            } catch let failure as TidepoolFailure {
                // The data set is gone or not ours any more: open a new one, once.
                guard case .http(let status, _) = failure, status == 403 || status == 404, !recreated else { throw failure }
                recreated = true
                store.updateState { $0.datasetId = nil }
                run.datasetId = try await createDataset(session: session, builder: builder, now: clock())
            }
        }
    }
}

// MARK: - Sign-in session

/// Shows Tidepool's sign-in page and waits for the redirect back to the app.
final class TidepoolWebAuthentication: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    @MainActor func start(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let authentication = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let callbackURL = callbackURL {
                    continuation.resume(returning: callbackURL)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: TidepoolFailure.cancelled)
                } else {
                    continuation.resume(throwing: TidepoolFailure.network(error?.localizedDescription ?? ""))
                }
            }
            authentication.presentationContextProvider = self
            authentication.prefersEphemeralWebBrowserSession = false
            session = authentication
            if !authentication.start() {
                continuation.resume(throwing: TidepoolFailure.invalid(TidepoolTexts.text("failureNoSession", "The sign-in page could not be opened.")))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
            return window ?? ASPresentationAnchor()
        }
    }
}

// MARK: - Manager

/// Called by the coordinator when a new reading is stored, next to the Nightscout and Dexcom Share uploads. Does nothing
/// until the person has signed in and switched the upload on.
@MainActor final class TidepoolManager {
    static let shared = TidepoolManager()

    private let store: TidepoolStore
    private let client: TidepoolClient
    private let webAuthentication = TidepoolWebAuthentication()
    private var source: TidepoolDataSource?
    private var running = false
    private var currentTask: Task<Void, Never>?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryTidepool)

    init(store: TidepoolStore = .shared, client: TidepoolClient = TidepoolClient()) {
        self.store = store
        self.client = client
    }

    func configure(coreDataManager: CoreDataManager, bgReadingsAccessor: BgReadingsAccessor) {
        source = TidepoolCoreDataSource(coreDataManager: coreDataManager, bgReadingsAccessor: bgReadingsAccessor)
    }

    var isSignedIn: Bool { store.session != nil }

    var isRunning: Bool { running }

    /// Offered a new reading: starts a sync when one is due.
    func processNewData(now: Date = Date()) {
        guard store.settings.enabled, store.session != nil, !running else { return }
        let interval = TidepoolDefaults.minimumSyncInterval * (ExperimentalPowerSaving.isActive() ? 2 : 1)
        if let last = store.state.lastAttemptAt, now.timeIntervalSince(last) < interval { return }
        guard let source = source else { return }
        running = true
        let background = TidepoolBackgroundTask()
        background.begin { [weak self] in self?.currentTask?.cancel() }
        let engine = TidepoolSyncEngine(store: store, client: client, source: source)
        currentTask = Task { @MainActor [weak self] in
            let result = await engine.run()
            self?.running = false
            self?.currentTask = nil
            background.end()
            self?.noteResult(result)
        }
    }

    /// The "Upload now" button: one run, whatever the interval says.
    func uploadNow() async -> TidepoolRunResult {
        guard let source = source else { return TidepoolRunResult(outcome: .failed(TidepoolTexts.text("failureNotReady", "The app is still starting."))) }
        guard !running else { return TidepoolRunResult(outcome: .failed(TidepoolTexts.text("failureBusy", "An upload is already running."))) }
        running = true
        let result = await TidepoolSyncEngine(store: store, client: client, source: source).run()
        running = false
        noteResult(result)
        return result
    }

    /// Forgets how far the readings were sent: the next run sends the backfill period again.
    func sendAgain() {
        store.updateState { $0.cursor = nil }
    }

    func signIn(forceLogin: Bool, now: Date = Date()) async throws {
        let settings = store.settings
        guard let scheme = settings.callbackScheme else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureRedirect", "The redirect address is not valid."))
        }
        let verifier = TidepoolPKCE.randomToken(byteCount: 64)
        let state = TidepoolPKCE.randomToken(byteCount: 16)
        guard let url = TidepoolAuthorization.url(environment: settings.environment, clientId: settings.effectiveClientId,
                                                  redirectURI: settings.effectiveRedirectURI, state: state,
                                                  challenge: TidepoolPKCE.challenge(forVerifier: verifier), loginHint: store.lastEmail,
                                                  forceLogin: forceLogin) else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureRedirect", "The redirect address is not valid."))
        }
        let callback = try await webAuthentication.start(url: url, callbackScheme: scheme)
        let code: String
        switch TidepoolCallback.parse(callback, expectedState: state) {
        case .error(let message): throw TidepoolFailure.invalid(message)
        case .code(let value): code = value
        }
        let tokens = try await client.exchange(code: code, verifier: verifier, environment: settings.environment,
                                               clientId: settings.effectiveClientId, redirectURI: settings.effectiveRedirectURI, now: now)
        var subject = TidepoolJWT.subject(tokens.accessToken)
        var email: String?
        if let info = try? await client.userInfo(environment: settings.environment, accessToken: tokens.accessToken) {
            if let value = info.subject, !value.isEmpty { subject = value }
            email = info.email
        }
        guard let userId = subject else {
            throw TidepoolFailure.invalid(TidepoolTexts.text("failureNoUser", "Tidepool did not say whose account this is."))
        }
        let session = TidepoolSession(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, accessExpiresAt: tokens.expiresAt,
                                      userId: userId, email: email, environment: settings.environment, clientId: settings.effectiveClientId)
        store.updateState { $0 = TidepoolState() }
        store.saveSession(session)
    }

    func signOut() {
        if let session = store.session, let refreshToken = session.refreshToken {
            let client = self.client
            Task { await client.logout(environment: session.environment, clientId: session.clientId, refreshToken: refreshToken) }
        }
        currentTask?.cancel()
        store.signOut()
    }

    private func noteResult(_ result: TidepoolRunResult) {
        let ok: Bool
        if case .failed = result.outcome { ok = false } else { ok = true }
        trace("in TidepoolManager, run readings = %{public}@, treatments = %{public}@, rejected = %{public}@, ok = %{public}@", log: log,
              category: ConstantsLog.categoryTidepool, type: ok ? .info : .error,
              result.readings.description, result.treatments.description, result.rejected.description, ok.description)
    }
}

/// Keeps the app running for the seconds a sync needs when a Bluetooth wake has started it. When iOS takes the time
/// back, the sync is cancelled and goes on with the next reading.
@MainActor private final class TidepoolBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(onExpiration: @escaping () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Tidepool upload") { [weak self] in
            onExpiration()
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        let finished = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(finished)
    }
}
