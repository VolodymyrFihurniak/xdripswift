import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Optional upload of Libre 2 and Libre 3 readings to the person's LibreView account, so that LibreLinkUp followers see
// them. The requests are the ones Juggluco sends (via ctqvva/glucy, net/libreview, GPL-3.0): the app presents itself as
// Abbott's Android app. See docs/libreview-upload.md.

// MARK: - Sensor

/// Abbott sensor families LibreView takes. No other sensor is ever uploaded.
enum LibreViewFamily: String, Codable, CaseIterable {
    case libre2
    case libre3
}

struct LibreViewSensor: Equatable {
    let family: LibreViewFamily
    /// 11 characters for Libre 2, 9 or more for Libre 3
    let serial: String
    let activation: Date
}

/// One stored glucose reading of the sensor.
struct LibreViewReading: Equatable {
    let date: Date
    let mgDl: Double
    /// mg/dL per minute, nil when the app hides the trend
    let trend: Double?
}

// MARK: - Record numbers, trend, time

/// LibreView identifies each value by a record number that Juggluco derives from the sensor's serial number.
enum LibreViewRecordNumber {
    /// Abbott's serial alphabet, without B, I, O and S, which read as 8, 1, 0 and 5
    private static let alphabet = Array("0123456789ACDEFGHJKLMNPQRTUVWXYZ")

    private static func value(of character: Character) -> UInt64 {
        var letter = Character(character.uppercased())
        switch letter {
        case "B": letter = "8"
        case "I": letter = "1"
        case "O": letter = "0"
        case "S": letter = "5"
        default: break
        }
        return UInt64(alphabet.firstIndex(of: letter) ?? 0)
    }

    /// The part of a sensor's record numbers that stays the same; the sensor minute is added to it
    static func base(serial: String, family: LibreViewFamily) -> Int64 {
        let characters: Substring
        let shift: UInt64
        switch family {
        case .libre2:
            characters = serial.dropFirst()
            shift = 14
        case .libre3:
            characters = serial.suffix(9)
            shift = 19
        }
        let folded = characters.reduce(UInt64(0)) { ($0 << 5) | value(of: $1) }
        return Int64(bitPattern: folded << shift)
    }
}

enum LibreViewTrend {
    /// The names of Libre's arrows, at Libre's thresholds of 1 and 2 mg/dL a minute
    static func name(perMinute: Double?) -> String {
        guard let slope = perMinute, slope.isFinite else { return "Undetermined" }
        switch slope {
        case ..<(-2): return "FallingQuickly"
        case ..<(-1): return "Falling"
        case ...1: return "Stable"
        case ...2: return "Rising"
        default: return "RisingQuickly"
        }
    }
}

enum LibreViewTimestamp {
    /// "2026-11-30T00:53:20.125Z"
    static func utc(_ date: Date) -> String {
        format(date, offsetSeconds: 0) + "Z"
    }

    /// "2026-11-30T02:53:20.125+02:00"
    static func local(_ date: Date, timeZone: TimeZone) -> String {
        let offset = timeZone.secondsFromGMT(for: date)
        let minutes = abs(offset) / 60
        return format(date, offsetSeconds: offset) + String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", minutes / 60, minutes % 60)
    }

    private static func format(_ date: Date, offsetSeconds: Int) -> String {
        let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        let seconds = milliseconds >= 0 ? milliseconds / 1000 : (milliseconds - 999) / 1000
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                            from: Date(timeIntervalSince1970: TimeInterval(seconds + Int64(offsetSeconds))))
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%03d",
                      parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!, parts.second!,
                      Int(milliseconds - seconds * 1000))
    }
}

// MARK: - History

/// A history value ready to send.
struct LibreViewEntry: Equatable {
    let recordNumber: Int64
    let date: Date
    let mgDl: Double
}

/// History entries to send, and where the next upload starts.
struct LibreViewHistory: Equatable {
    var entries: [LibreViewEntry]
    var cursor: Int?
}

/// Which stored readings become LibreView history, as Juggluco chooses them: a mean per quarter hour for Libre 2,
/// the value of every fifth minute for Libre 3.
enum LibreViewHistoryPlanner {
    /// The sensor minute a reading was taken in
    static func minute(of date: Date, activation: Date) -> Int {
        Int((date.timeIntervalSince(activation) / 60).rounded())
    }

    /// One reading per sensor minute, the last one of a minute winning
    private static func byMinute(_ readings: [LibreViewReading], activation: Date) -> [Int: LibreViewReading] {
        var minutes = [Int: LibreViewReading]()
        for reading in readings.sorted(by: { $0.date < $1.date }) where reading.mgDl.isFinite && reading.mgDl > 0 {
            let minute = minute(of: reading.date, activation: activation)
            if minute >= 0 { minutes[minute] = reading }
        }
        return minutes
    }

    /// Libre 2: whole quarter hours only (minutes id-7 to id+7), from the first one that starts after `cursor`,
    /// the first sensor minute not sent yet.
    static func libre2(readings: [LibreViewReading], activation: Date, cursor: Int?, base: Int64) -> LibreViewHistory {
        let unsent = LibreViewHistory(entries: [], cursor: cursor)
        let minutes = byMinute(readings, activation: activation)
        let pending = minutes.keys.filter { $0 >= (cursor ?? 0) }.sorted()
        guard let first = pending.first, var last = pending.last else { return unsent }
        // the newest quarter hour counts once its last minute is in
        let past = last % 15
        if past != 7 {
            let end = last - (past > 7 ? past - 7 : 15 - (7 - past))
            guard let complete = pending.last(where: { $0 <= end }) else { return unsent }
            last = complete
        }
        let start = cursor ?? first
        let previous = (start + 6) / 15 * 15
        let usable = pending.filter { $0 <= last }
        let buckets = Dictionary(grouping: usable.filter { $0 >= previous + 8 }) { ($0 + 7) / 15 * 15 }
        var entries = [LibreViewEntry]()
        var sent: Int?
        for bucket in buckets.keys.sorted() where bucket + 7 <= last {
            let members = buckets[bucket]!.sorted()
            let values = members.map { minutes[$0]!.mgDl }
            let seconds = members.map { Int64(minutes[$0]!.date.timeIntervalSince1970.rounded(.down)) }
            entries.append(LibreViewEntry(
                recordNumber: base | Int64(bucket),
                date: Date(timeIntervalSince1970: TimeInterval(seconds.reduce(0, +) / Int64(seconds.count))),
                mgDl: (values.reduce(0, +) / Double(values.count)).rounded()))
            sent = members.last
        }
        // minutes before the first whole quarter hour are never sent: move past them
        let next = sent ?? usable.last { $0 < previous + 8 }
        return LibreViewHistory(entries: entries, cursor: next.map { $0 + 1 } ?? cursor)
    }

    /// Libre 3: the stored value of each fifth minute. `cursor` is the next such slot (slot 5 is minute 25). A slot
    /// without a value holds the cursor while the sensor's backfill may still bring it, for half an hour.
    static func libre3(readings: [LibreViewReading], activation: Date, cursor: Int?, base: Int64) -> LibreViewHistory {
        let minutes = byMinute(readings, activation: activation)
        guard let firstMinute = minutes.keys.min(), let newest = minutes.values.map(\.date).max(),
              newest >= activation else { return LibreViewHistory(entries: [], cursor: cursor) }
        let end = min(Int(newest.timeIntervalSince(activation)) / 300 + 1, (1 << 14) - 1)
        var slot = cursor ?? (firstMinute + 4) / 5
        var entries = [LibreViewEntry]()
        while slot < end {
            let lifeCount = slot * 5
            if let reading = minutes[lifeCount] {
                entries.append(LibreViewEntry(recordNumber: base | Int64(lifeCount), date: reading.date, mgDl: reading.mgDl))
            } else if activation.addingTimeInterval(TimeInterval(lifeCount * 60 + 30 * 60)) > newest {
                break
            }
            slot += 1
        }
        return LibreViewHistory(entries: entries, cursor: slot)
    }
}

// MARK: - Account and server

/// The server a Libre 2 account lives on. Juggluco picks GB for mmol/L and FR for mg/dL.
enum LibreViewCountry: String, CaseIterable, Codable {
    case gb = "GB"
    case fr = "FR"
    case nl = "NL"
    case pl = "PL"
    case ru = "RU"

    static func automatic(usesMgDl: Bool) -> LibreViewCountry {
        usesMgDl ? .fr : .gb
    }
}

struct LibreViewConfiguration: Codable, Equatable {
    /// the Abbott file it was read from
    var source: String
    var baseURL: String
    var apiKey: String?
    var fetchedAt: Date
}

/// Parts of the account a Libre 3 sensor registration repeats back
struct LibreViewProfile: Codable, Equatable {
    var dateOfBirth = 0
    var firstName = ""
    var lastName = ""
    var guardianFirstName = ""
    var guardianLastName = ""
}

struct LibreViewFamilySession: Codable, Equatable {
    var deviceID: String
    var configuration: LibreViewConfiguration?
    var token: String?
    var profile: LibreViewProfile?
}

/// Kept in the Keychain: the sign-in and what LibreView handed out for it
struct LibreViewSecrets: Codable, Equatable {
    var email: String
    var password: String
    var sessions: [String: LibreViewFamilySession] = [:]
}

protocol LibreViewSecretStoring {
    func load() -> LibreViewSecrets?
    func save(_ secrets: LibreViewSecrets) throws
    func delete()
}

// MARK: - State

struct LibreViewSensorState: Codable, Equatable {
    var registered = false
    var sensorStartSent = false
    /// Libre 2: the first sensor minute not sent yet. Libre 3: the next five-minute slot.
    var cursor: Int?
    var lastCurrentMinute: Int?
    var lastSeen: Date?
    var activation: Date?
}

/// Where the upload stands. Kept in UserDefaults, outside backups.
struct LibreViewState: Codable, Equatable {
    var account = ""
    /// nil while the upload is off; no reading from before this moment goes into the history
    var enabledSince: Date?
    var sensors: [String: LibreViewSensorState] = [:]
    var failures = 0
    var nextAttempt: Date?
    var lockedUntil: Date?
    /// set when LibreView refused the sign-in: nothing is sent until the person acts
    var needsSignIn = false
    var lastSuccess: Date?
    var lastError: LibreViewError?

    /// Turning the upload on starts the history at this moment: nothing from the time it was off is sent.
    mutating func enable(at now: Date) {
        enabledSince = now
        for serial in Array(sensors.keys) { sensors[serial]?.cursor = nil }
        retry()
    }

    mutating func disable() {
        enabledSince = nil
    }

    /// The person asks to try again. A server lockout still stands.
    mutating func retry() {
        needsSignIn = false
        failures = 0
        nextAttempt = nil
        lastError = nil
    }

    /// What was sent belongs to the account it was sent to.
    mutating func startOver(account: String, at now: Date) {
        self = LibreViewState(account: account, enabledSince: enabledSince == nil ? nil : now)
    }

    mutating func record(_ error: LibreViewError, at now: Date) {
        lastError = error
        switch error {
        case .locked(let seconds):
            lockedUntil = now.addingTimeInterval(TimeInterval(seconds))
        case .signInRefused:
            needsSignIn = true
        default:
            failures += 1
            nextAttempt = now.addingTimeInterval(min(60 * pow(2, Double(failures - 1)), 15 * 60))
        }
    }
}

protocol LibreViewStateStoring {
    func load() -> LibreViewState
    func save(_ state: LibreViewState)
}

// MARK: - Errors

enum LibreViewError: Error, Codable, Equatable {
    case network(String)
    case http(Int)
    case invalidResponse
    case server(status: Int, reason: String)
    case signInRefused(status: Int, reason: String)
    case locked(seconds: Int)
    case staleToken
    case wrongDevice
}

// MARK: - Phone

/// What LibreView is told about the app's settings and the phone
struct LibreViewPhone: Equatable {
    var usesMgDl: Bool
    var lowMgDl: Int
    var highMgDl: Int
    var uses24HourClock: Bool
    /// "uk"
    var language: String
    /// "uk-UA"
    var culture: String
    /// "iPhone16,1"
    var model: String
    var timeZone: TimeZone
    var country: LibreViewCountry
}

// MARK: - Requests

enum LibreViewEndpoints {
    /// Abbott's file that names the server and its API key
    static func configurationSource(_ family: LibreViewFamily, country: LibreViewCountry) -> String {
        switch family {
        case .libre2:
            return "https://fsll.freestyleserver.com/Payloads/Mobile/FSLibreLink/Android/Config/FSLibreLink_Android_2.10_\(country.rawValue)_config.json"
        case .libre3:
            return "https://fsll3.freestyleserver.com/Payloads/Mobile/FSLibre3/Android/Assets/3.3.0/DE.json"
        }
    }

    /// Credentials and readings only travel over https.
    static func secureURL(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }
}

/// The requests of Abbott's Android apps as Juggluco sends them
enum LibreViewRequests {
    private static let androidRelease = "14"
    private static let androidSDK = "34"

    private static func gateway(_ family: LibreViewFamily) -> String {
        family == .libre2 ? "FSLibreLink.Android" : "FSLibreLink3.Android"
    }

    private static func request(_ method: String, _ path: String, session: LibreViewFamilySession,
                                headers: [String: String], body: [String: Any]) throws -> URLRequest {
        guard let configuration = session.configuration,
              let url = LibreViewEndpoints.secureURL(configuration.baseURL + path) else { throw LibreViewError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    private static func libre3Headers(session: LibreViewFamilySession, token: String, phone: LibreViewPhone) -> [String: String] {
        ["Content-Type": "application/json",
         "Platform": "Android",
         "Version": "3.3.0",
         "Abbott-ADC-App-Platform": "Android/\(androidRelease)/FSL3/3.3.0.9092",
         "Accept-Language": phone.culture,
         "x-api-key": session.configuration?.apiKey ?? "",
         "x-newyu-token": token]
    }

    private static func libre2Headers(phone: LibreViewPhone) -> [String: String] {
        ["Content-Type": "application/json; charset=utf-8",
         "Abbott-ADC-App-Platform": "Android/\(androidRelease)/FSLL/2.10.1.10406",
         "Accept-Language": "\(phone.culture), \(phone.language);q=0.8"]
    }

    static func authentication(session: LibreViewFamilySession, family: LibreViewFamily, email: String, password: String,
                               setDevice: Bool, phone: LibreViewPhone) throws -> URLRequest {
        try request("POST", "/api/nisperson/getauthentication", session: session,
                    headers: family == .libre3 ? libre3Headers(session: session, token: "", phone: phone) : libre2Headers(phone: phone),
                    body: ["Culture": phone.culture, "DeviceId": session.deviceID, "Password": password,
                           "SetDevice": setDevice, "UserName": email, "Domain": "Libreview", "GatewayType": gateway(family)])
    }

    /// Libre 2's app reads the account after signing in; the answer is not used.
    static func accountInfo(session: LibreViewFamilySession, token: String, phone: LibreViewPhone) throws -> URLRequest {
        try request("POST", "/api/nisperson/getAccountInfo", session: session, headers: libre2Headers(phone: phone),
                    body: ["UserToken": token, "Domain": "Libreview", "GatewayType": gateway(.libre2)])
    }

    /// Tells LibreView which sensor the account is wearing
    static func registration(session: LibreViewFamilySession, sensor: LibreViewSensor, token: String) throws -> URLRequest {
        var body: [String: Any] = ["UserToken": token, "Domain": "Libreview", "GatewayType": gateway(sensor.family)]
        switch sensor.family {
        case .libre2:
            body["DomainData"] = "{\"activeSensor\":\"\(sensor.serial)\"}"
        case .libre3:
            let profile = session.profile ?? LibreViewProfile()
            body["DomainData"] = "{\n \"activeSensor\" : \"\(sensor.serial.suffix(9))\"\n}"
            body["DateOfBirth"] = profile.dateOfBirth
            body["FirstName"] = profile.firstName
            body["LastName"] = profile.lastName
            body["GuardianFirstName"] = profile.guardianFirstName
            body["GuardianLastName"] = profile.guardianLastName
        }
        return try request("PUT", "/api/nisperson", session: session,
                           headers: ["Content-Type": "application/json; charset=UTF-8"], body: body)
    }

    static func measurements(session: LibreViewFamilySession, sensor: LibreViewSensor, token: String, phone: LibreViewPhone,
                             now: Date, current: LibreViewReading?, history: [LibreViewEntry],
                             includesSensorStart: Bool) throws -> URLRequest {
        let body = LibreViewBody(sensor: sensor, deviceID: session.deviceID, phone: phone, now: now, current: current,
                                 history: history, includesSensorStart: includesSensorStart).document(token: token)
        var request = try request("POST", "/api/measurements", session: session,
                                  headers: sensor.family == .libre3
                                      ? libre3Headers(session: session, token: token, phone: phone)
                                      : ["Content-Type": "application/json"],
                                  body: body)
        request.timeoutInterval = 60
        return request
    }
}

/// The measurement document
private struct LibreViewBody {
    let sensor: LibreViewSensor
    let deviceID: String
    let phone: LibreViewPhone
    let now: Date
    let current: LibreViewReading?
    let history: [LibreViewEntry]
    let includesSensorStart: Bool

    private var base: Int64 { LibreViewRecordNumber.base(serial: sensor.serial, family: sensor.family) }

    private func local(_ date: Date) -> String { LibreViewTimestamp.local(date, timeZone: phone.timeZone) }

    private var miscellaneous: [String: Any] {
        ["selectedLanguage": phone.language,
         "valueGlucoseTargetRangeLowInMgPerDl": phone.lowMgDl,
         "valueGlucoseTargetRangeHighInMgPerDl": phone.highMgDl,
         "selectedTimeFormat": phone.uses24HourClock ? "24hr" : "12hr",
         "selectedCarbType": "grams of carbs"]
    }

    private var device: [String: Any] {
        ["hardwareDescriptor": phone.model,
         "hardwareName": "Apple",
         "modelName": sensor.family == .libre2
             ? "com.freestylelibre.app.\(phone.country.rawValue.lowercased())" : "com.freestylelibre3.app.de",
         "osType": "Android",
         "osVersion": "34",
         "uniqueIdentifier": deviceID]
    }

    private func decimal(_ value: Double) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.1f", value), locale: Locale(identifier: "en_US_POSIX"))
    }

    private var currentEntry: [String: Any]? {
        guard let current else { return nil }
        let minute = LibreViewHistoryPlanner.minute(of: current.date, activation: sensor.activation)
        let trend = LibreViewTrend.name(perMinute: current.trend)
        switch sensor.family {
        case .libre2:
            let value = Int(current.mgDl.rounded())
            return ["valueInMgPerDl": value,
                    "extendedProperties": ["factoryTimestamp": LibreViewTimestamp.utc(current.date), "isViewed": "false",
                                           "lowOutOfRange": value < 40 ? "true" : "false",
                                           "highOutOfRange": value > 500 ? "true" : "false",
                                           "trendArrow": trend, "isActionable": "true", "isFirstAfterTimeChange": "false"],
                    "recordNumber": minute * 256,
                    "timestamp": local(current.date)]
        case .libre3:
            return ["valueInMgPerDl": decimal(current.mgDl),
                    "extendedProperties": ["trendArrow": trend, "isActionable": true, "isViewed": false,
                                           "factoryTimestamp": LibreViewTimestamp.utc(current.date),
                                           "isFirstAfterTimeChange": false],
                    "recordNumber": base | Int64(minute),
                    "timestamp": local(current.date)]
        }
    }

    private var historyEntries: [[String: Any]] {
        history.map { entry in
            var properties: [String: Any] = ["factoryTimestamp": LibreViewTimestamp.utc(entry.date), "isFirstAfterTimeChange": false]
            if sensor.family == .libre3 { properties["canMerge"] = true }
            return ["valueInMgPerDl": sensor.family == .libre3 ? decimal(entry.mgDl) : NSDecimalNumber(value: Int(entry.mgDl.rounded())),
                    "extendedProperties": properties,
                    "recordNumber": entry.recordNumber,
                    "timestamp": local(entry.date)]
        }
    }

    private var sensorStart: [String: Any] {
        let type = "com.abbottdiabetescare.informatics.sensorstart"
        switch sensor.family {
        case .libre2:
            return ["type": type,
                    "extendedProperties": ["factoryTimestamp": LibreViewTimestamp.utc(sensor.activation), "gmin": "40",
                                           "gmax": "500", "latejoin": "false", "puckGen": "3", "wearDuration": "20160",
                                           "warmupTime": "60", "isStreaming": "true", "productType": "3"],
                    "recordNumber": base,
                    "timestamp": local(sensor.activation)]
        case .libre3:
            return ["type": type,
                    "extendedProperties": ["factoryTimestamp": LibreViewTimestamp.utc(sensor.activation), "puckGen": 0,
                                           "wearDuration": 21600, "warmupTime": 60, "productType": 4],
                    "recordNumber": base,
                    "timestamp": local(now)]
        }
    }

    private static let libre2Capabilities = [
        "scheduledContinuousGlucose", "unscheduledContinuousGlucose", "currentGlucose", "bloodGlucose", "insulin", "food",
    ] + ["exercise", "customnote", "ondemandalarm.low", "ondemandalarm.high", "ondemandalarm.projectedlow",
         "ondemandalarm.projectedhigh", "sensorstart", "error", "isfGlucoseAlarm", "alarmSetting", "sensorend",
         "bleDisconnect", "bleReconnect"].map { "generic-com.abbottdiabetescare.informatics." + $0 }

    private static let libre3Capabilities = [
        "scheduledContinuousGlucose", "unscheduledContinuousGlucose", "currentGlucose", "insulin", "food",
    ] + ["exercise", "ondemandalarm.low", "ondemandalarm.high", "ondemandalarm.projectedlow",
         "ondemandalarm.projectedhigh", "customnote", "sensorstart", "sensorEnd", "isfGlucoseAlarm", "alarmSetting",
         "bleDisconnect", "bleReconnect", "error"].map { "generic-com.abbottdiabetescare.informatics." + $0 }

    func document(token: String) -> [String: Any] {
        var log: [String: Any] = [
            "currentGlucoseEntries": currentEntry.map { [$0] } ?? [],
            "foodEntries": [Any](),
            "genericEntries": includesSensorStart ? [sensorStart] : [],
            "insulinEntries": [Any](),
            "scheduledContinuousGlucoseEntries": historyEntries,
            "unscheduledContinuousGlucoseEntries": [Any](),
        ]
        var settings: [String: Any] = ["factoryConfig": ["UOM": phone.usesMgDl ? "mg/dL" : "mmol/L"],
                                       "timestamp": local(now)]
        var data: [String: Any] = ["header": ["device": device]]
        switch sensor.family {
        case .libre2:
            settings["firmwareVersion"] = "2.12.0"
            var miscellaneous = miscellaneous
            miscellaneous["isStreaming"] = true
            settings["miscellaneous"] = miscellaneous
            data["connectedDevices"] = ["insulinDevices": [Any]()]
            data["forceUpload"] = false
            log["bloodGlucoseEntries"] = [Any]()
            log["ketoneEntries"] = [Any]()
            log["capabilities"] = Self.libre2Capabilities
            log["device"] = device
        case .libre3:
            settings["firmwareVersion"] = "3.3.0"
            settings["miscellaneous"] = miscellaneous
            log["capabilities"] = Self.libre3Capabilities
        }
        data["deviceSettings"] = settings
        data["measurementLog"] = log
        return ["DeviceData": data, "UserToken": token, "Domain": "Libreview", "GatewayType": sensor.family == .libre2
                    ? "FSLibreLink.Android" : "FSLibreLink3.Android"]
    }
}

// MARK: - Replies

enum LibreViewReply {
    /// The reply's JSON when LibreView's own status is 0
    static func object(data: Data, http: Int) throws -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = (object["status"] as? NSNumber)?.intValue else {
            if http == 429 { throw LibreViewError.locked(seconds: 300) }
            throw http == 200 ? LibreViewError.invalidResponse : LibreViewError.http(http)
        }
        if status == 0 { return object }
        let reason = object["reason"] as? String
        let data = object["data"] as? [String: Any]
        switch (status, reason) {
        case (429, _):
            let lockout = (data?["data"] as? [String: Any])?["lockout"] as? NSNumber
            throw LibreViewError.locked(seconds: lockout?.intValue ?? 300)
        case (20, "wrongDeviceInToken"):
            throw LibreViewError.staleToken
        case (20, "wrongDeviceForUser"):
            throw LibreViewError.wrongDevice
        default:
            throw LibreViewError.server(status: status, reason: reason ?? data?["message"] as? String ?? "")
        }
    }
}

// MARK: - Engine

protocol LibreViewTransport {
    /// the body and HTTP status of the reply
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

enum LibreViewOutcome: Equatable {
    case off
    case notSignedIn
    case needsSignIn
    case waiting
    case busy
    case nothingNew
    case uploaded(current: Bool, history: Int)
    case failed(LibreViewError)
}

/// Sends what is new since the last upload: the newest reading as the current one, and the history around it.
@MainActor
final class LibreViewEngine {
    /// LibreView limits how often it may be written to; a reading a minute is all a sensor gives
    private static let minimumInterval: TimeInterval = 30
    private static let historyReach: TimeInterval = 89 * 24 * 60 * 60
    private static let configurationLifetime: TimeInterval = 7 * 24 * 60 * 60
    private static let currentAge: TimeInterval = 5 * 60
    /// Libre 2 Plus and Libre 3 Plus run for 15 days: an older sensor is not registered any more
    private static let longestWear: TimeInterval = 15 * 24 * 60 * 60
    private static let sensorMemory: TimeInterval = 30 * 24 * 60 * 60

    private let transport: LibreViewTransport
    private let secretStore: LibreViewSecretStoring
    private let stateStore: LibreViewStateStoring
    private let now: () -> Date
    private let newDeviceID: () -> String
    private var isRunning = false

    init(transport: LibreViewTransport, secrets: LibreViewSecretStoring, state: LibreViewStateStoring,
         now: @escaping () -> Date = Date.init, newDeviceID: @escaping () -> String = { UUID().uuidString.lowercased() }) {
        self.transport = transport
        self.secretStore = secrets
        self.stateStore = state
        self.now = now
        self.newDeviceID = newDeviceID
    }

    /// `readings` gives the sensor's stored readings from a date on.
    func sync(sensor: LibreViewSensor, phone: LibreViewPhone, readings: (Date) -> [LibreViewReading]) async -> LibreViewOutcome {
        var state = stateStore.load()
        guard state.enabledSince != nil else { return .off }
        guard let secrets = secretStore.load(), !secrets.email.isEmpty, !secrets.password.isEmpty else { return .notSignedIn }
        let date = now()
        let account = secrets.email.lowercased()
        if state.account != account {
            if state.account.isEmpty { state.account = account } else { state.startOver(account: account, at: date) }
            stateStore.save(state)
        }
        guard !state.needsSignIn else { return .needsSignIn }
        if let locked = state.lockedUntil, date < locked { return .waiting }
        if let next = state.nextAttempt, date < next { return .waiting }
        guard !isRunning, let enabledSince = state.enabledSince else { return .busy }
        isRunning = true
        defer { isRunning = false }

        let sensorState = state.sensors[sensor.serial] ?? LibreViewSensorState()
        // the start as the first upload saw it: a later one differs by the rounding of the sensor's age
        let sensor = LibreViewSensor(family: sensor.family, serial: sensor.serial,
                                     activation: sensorState.activation ?? sensor.activation)
        var historyStart = max(enabledSince, sensor.activation, date.addingTimeInterval(-Self.historyReach))
        if let cursor = sensorState.cursor {
            let minutes = sensor.family == .libre2 ? cursor : cursor * 5
            historyStart = max(historyStart, sensor.activation.addingTimeInterval(TimeInterval(minutes * 60 - 90)))
        }
        let stored = readings(min(historyStart, date.addingTimeInterval(-2 * Self.currentAge)))
            .filter { $0.date >= sensor.activation && $0.date <= date.addingTimeInterval(60) && $0.mgDl.isFinite && $0.mgDl > 0 }
            .sorted { $0.date < $1.date }

        var current = stored.last
        var currentMinute: Int?
        if let newest = current {
            let minute = LibreViewHistoryPlanner.minute(of: newest.date, activation: sensor.activation)
            if date.timeIntervalSince(newest.date) <= Self.currentAge, minute > (sensorState.lastCurrentMinute ?? -1) {
                currentMinute = minute
            } else {
                current = nil
            }
        }
        let base = LibreViewRecordNumber.base(serial: sensor.serial, family: sensor.family)
        let inHistory = stored.filter { $0.date >= historyStart }
        let history = sensor.family == .libre2
            ? LibreViewHistoryPlanner.libre2(readings: inHistory, activation: sensor.activation, cursor: sensorState.cursor, base: base)
            : LibreViewHistoryPlanner.libre3(readings: inHistory, activation: sensor.activation, cursor: sensorState.cursor, base: base)
        // Libre 2 announces the sensor with its first history, Libre 3 with a current reading
        let includesSensorStart = !sensorState.sensorStartSent
            && (sensor.family == .libre2 ? !history.entries.isEmpty : current != nil)

        let enabled = enabledSince
        func update(_ change: (inout LibreViewState) -> Void) {
            var fresh = stateStore.load()
            // turned off, on again or signed in elsewhere while the request ran
            guard fresh.account == account, fresh.enabledSince == enabled else { return }
            change(&fresh)
            stateStore.save(fresh)
        }

        guard current != nil || !history.entries.isEmpty else {
            if history.cursor != sensorState.cursor {
                update {
                    $0.sensors[sensor.serial, default: LibreViewSensorState()].cursor = history.cursor
                    $0.sensors[sensor.serial]?.activation = sensor.activation
                }
            }
            return .nothingNew
        }

        do {
            if !sensorState.registered, date < sensor.activation.addingTimeInterval(Self.longestWear) {
                try await withSession(sensor.family, phone: phone) { session, token in
                    _ = try await self.reply(to: LibreViewRequests.registration(session: session, sensor: sensor, token: token))
                }
                update {
                    $0.sensors[sensor.serial, default: LibreViewSensorState()].registered = true
                    $0.sensors[sensor.serial]?.activation = sensor.activation
                    $0.sensors[sensor.serial]?.lastSeen = date
                }
            }
            try await withSession(sensor.family, phone: phone) { session, token in
                _ = try await self.reply(to: LibreViewRequests.measurements(
                    session: session, sensor: sensor, token: token, phone: phone, now: date, current: current,
                    history: history.entries, includesSensorStart: includesSensorStart))
            }
        } catch {
            let failure = error as? LibreViewError ?? .network(error.localizedDescription)
            // cut short because the app's background time ran out: the next reading takes it up again
            if !Task.isCancelled { update { $0.record(failure, at: date) } }
            return .failed(failure)
        }

        update { state in
            var sensorState = state.sensors[sensor.serial] ?? LibreViewSensorState()
            sensorState.cursor = history.cursor
            sensorState.activation = sensor.activation
            if let currentMinute { sensorState.lastCurrentMinute = currentMinute }
            if includesSensorStart { sensorState.sensorStartSent = true }
            sensorState.lastSeen = date
            state.sensors[sensor.serial] = sensorState
            state.sensors = state.sensors.filter { date.timeIntervalSince($0.value.lastSeen ?? date) < Self.sensorMemory }
            state.failures = 0
            state.nextAttempt = date.addingTimeInterval(Self.minimumInterval)
            state.lockedUntil = nil
            state.lastSuccess = date
            state.lastError = nil
        }
        return .uploaded(current: current != nil, history: history.entries.count)
    }

    /// Runs a request with a signed-in session, signing in again when LibreView no longer takes the token.
    private func withSession(_ family: LibreViewFamily, phone: LibreViewPhone,
                             _ perform: (LibreViewFamilySession, String) async throws -> Void) async throws {
        var refusals = 0
        while true {
            let session = try await session(family, phone: phone)
            do {
                guard let token = session.token else { throw LibreViewError.invalidResponse }
                try await perform(session, token)
                return
            } catch LibreViewError.staleToken where refusals < 2 {
                refusals += 1
                var renewed = session
                renewed.token = nil
                // the second time the server itself may have moved
                if refusals == 2 { renewed.configuration = nil }
                save(renewed, family: family)
            }
        }
    }

    private func session(_ family: LibreViewFamily, phone: LibreViewPhone) async throws -> LibreViewFamilySession {
        guard let secrets = secretStore.load() else { throw LibreViewError.signInRefused(status: 0, reason: "") }
        var session = secrets.sessions[family.rawValue] ?? LibreViewFamilySession(deviceID: newDeviceID())
        if secrets.sessions[family.rawValue] == nil { save(session, family: family) }

        let source = LibreViewEndpoints.configurationSource(family, country: phone.country)
        if session.configuration.map({ $0.source != source || now().timeIntervalSince($0.fetchedAt) > Self.configurationLifetime }) ?? true {
            let configuration = try await configuration(family, source: source)
            if configuration.baseURL != session.configuration?.baseURL { session.token = nil }
            session.configuration = configuration
            save(session, family: family)
        }
        if session.token == nil {
            try await signIn(&session, family: family, email: secrets.email, password: secrets.password, phone: phone)
            save(session, family: family)
        }
        return session
    }

    /// Keeps the session, unless the person changed the sign-in meanwhile.
    private func save(_ session: LibreViewFamilySession, family: LibreViewFamily) {
        // the state holds the account this upload started with
        guard var secrets = secretStore.load(), secrets.email.lowercased() == stateStore.load().account else { return }
        secrets.sessions[family.rawValue] = session
        try? secretStore.save(secrets)
    }

    private func signIn(_ session: inout LibreViewFamilySession, family: LibreViewFamily, email: String, password: String,
                        phone: LibreViewPhone) async throws {
        var setDevice = false
        while true {
            do {
                let object = try await reply(to: LibreViewRequests.authentication(
                    session: session, family: family, email: email, password: password, setDevice: setDevice, phone: phone))
                guard let result = object["result"] as? [String: Any],
                      let token = result["UserToken"] as? String else { throw LibreViewError.invalidResponse }
                session.token = token
                if family == .libre3 {
                    session.profile = LibreViewProfile(
                        dateOfBirth: (result["DateOfBirth"] as? NSNumber)?.intValue
                            ?? (result["DateOfBirth"] as? String).flatMap { Int($0) } ?? 0,
                        firstName: result["FirstName"] as? String ?? "",
                        lastName: result["LastName"] as? String ?? "",
                        guardianFirstName: result["GuardianFirstName"] as? String ?? "",
                        guardianLastName: result["GuardianLastName"] as? String ?? "")
                } else {
                    _ = try? await reply(to: LibreViewRequests.accountInfo(session: session, token: token, phone: phone))
                }
                return
            } catch LibreViewError.wrongDevice where !setDevice {
                // the account is bound to another device: take it over, as Abbott's app does on a new phone
                setDevice = true
            } catch LibreViewError.wrongDevice {
                throw LibreViewError.signInRefused(status: 20, reason: "wrongDeviceForUser")
            } catch LibreViewError.staleToken {
                throw LibreViewError.signInRefused(status: 20, reason: "wrongDeviceInToken")
            } catch LibreViewError.server(let status, let reason) {
                throw LibreViewError.signInRefused(status: status, reason: reason)
            }
        }
    }

    private func configuration(_ family: LibreViewFamily, source: String) async throws -> LibreViewConfiguration {
        var address = source
        if family == .libre3 {
            guard let next = try await file(at: address)["Configuration"] as? String else { throw LibreViewError.invalidResponse }
            address = next
        }
        let object = try await file(at: address)
        guard var base = object["newYuUrl"] as? String, LibreViewEndpoints.secureURL(base) != nil else {
            throw LibreViewError.invalidResponse
        }
        while base.hasSuffix("/") { base.removeLast() }
        return LibreViewConfiguration(source: source, baseURL: base,
                                      apiKey: object["newYuApiKey"].map { "\($0)" }, fetchedAt: now())
    }

    private func file(at address: String) async throws -> [String: Any] {
        guard let url = LibreViewEndpoints.secureURL(address) else { throw LibreViewError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, status) = try await send(request)
        guard status == 200 else { throw LibreViewError.http(status) }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LibreViewError.invalidResponse
        }
        return object
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            return try await transport.send(request)
        } catch let error as LibreViewError {
            throw error
        } catch {
            throw LibreViewError.network(error.localizedDescription)
        }
    }

    private func reply(to request: URLRequest) async throws -> [String: Any] {
        let (data, status) = try await send(request)
        return try LibreViewReply.object(data: data, http: status)
    }
}
