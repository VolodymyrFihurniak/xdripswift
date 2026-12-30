//
//  FollowerBgReading.swift
//  xdrip
//
//  Created by Paul Plant on 7/10/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import CryptoKit
import Foundation
import os

/// structure for bg reading data downloaded from one of the follower managers
/// this could be Nightscout for example
struct FollowerBgReading {
    
    var timeStamp: Date
    var sgv: Double
    
    init(timeStamp:Date, sgv:Double) {

        self.timeStamp = timeStamp
        self.sgv = sgv
        
    }
    
    /// creates an instance with parameter a json array as received from Nightscout
    init?(json:[String:Any]) {
        
        guard let sgv = json["sgv"] as? Double, let date = json["date"] as? Double else {return nil}
        
        self.sgv = sgv
        self.timeStamp = Date(timeIntervalSince1970: date/1000)
        
    }
    
    /// creates an instance with parameter a json array as received from LibreLinkUpFollowerManager
    init?(entry: RequestGraphResponseGlucoseMeasurement) {

        self.sgv = entry.ValueInMgPerDl.value
        self.timeStamp =  entry.FactoryTimestamp // Date(timeIntervalSince1970: date/1000)

    }

}

// MARK: - Follower by JSON address

/// What the JSON address answers with. Glucy's (JugglucoNG) "API source" knows the same two shapes.
enum JsonFollowerFormat: String, CaseIterable, Identifiable {
    case outboundJson = "outbound_json"
    case glucoWatchText = "gluco_watch_text"

    var id: String { rawValue }
}

struct JsonFollowerReading: Equatable {
    let date: Date
    let mgdl: Double
}

/// The sender's insulin and carbs on board, when the answer carries them.
struct JsonFollowerIob: Equatable {
    let iob: Double?
    let eiob: Double?
    let cob: Double?
    let date: Date
}

struct JsonFollowerPayload: Equatable {
    /// Oldest first, one per time.
    let readings: [JsonFollowerReading]
    let iob: JsonFollowerIob?
}

/// Reads what the address answers with, the way Glucy's (JugglucoNG) "API source" does; `tools/json_follower_reference`
/// runs its Kotlin on the JVM for the test values. Journal entries in an answer are not imported.
enum JsonFollowerParser {
    static func parse(_ body: String, format: JsonFollowerFormat, now: Date) throws -> JsonFollowerPayload {
        var reader = Reader(nowMillis: Int64(now.timeIntervalSince1970 * 1000))
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let readings: [JsonFollowerReading]
        switch format {
        case .outboundJson:
            readings = try reader.outboundJson(text)
        case .glucoWatchText:
            readings = reader.glucoWatchText(text)
        }
        var seen = Set<Date>()
        return JsonFollowerPayload(readings: readings.filter { seen.insert($0.date).inserted }.sorted { $0.date < $1.date },
                                   iob: reader.newestIob)
    }

    /// The address as typed, with `https://` added when it has no scheme. nil for anything that is not a web address.
    static func normalizedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowercased = trimmed.lowercased()
        let hasScheme = lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://")
        guard hasScheme || !trimmed.contains("://"),
              let url = URL(string: hasScheme ? trimmed : "https://" + trimmed),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    private struct Reader {
        /// Glucy's factor, kept so that the values are the same as its own.
        private static let mgDlPerMmol = Double(Float(18.0182))
        private static let earliestTimestamp: Int64 = 946_684_800_000
        private static let futureTolerance: Int64 = 10 * 60 * 1000

        let nowMillis: Int64
        /// The newest insulin and carbs seen anywhere in the answer.
        var newestIob: JsonFollowerIob?

        // MARK: JSON

        mutating func outboundJson(_ text: String) throws -> [JsonFollowerReading] {
            guard !text.isEmpty else { return [] }
            let root = try JSONSerialization.jsonObject(with: Data(text.utf8))
            note(insulin(in: root))
            let entries: [Any]
            if let object = root as? [String: Any] {
                entries = (object["readings"] as? [Any]) ?? (object["entries"] as? [Any]) ?? [object]
            } else {
                entries = root as? [Any] ?? []
            }
            return entries.compactMap { ($0 as? [String: Any]).flatMap { reading($0) } }
        }

        private func reading(_ entry: [String: Any]) -> JsonFollowerReading? {
            guard let primary = positive(entry, ["glucose_mgdl", "sgv", "mgdl", "calibrated_glucose_mgdl", "calibrated_mgdl", "calibratedMgdl"])
                    ?? positive(entry, ["glucose_mmol", "mmol", "calibrated_glucose_mmol", "calibrated_mmol"]).map({ $0 * Self.mgDlPerMmol }),
                  let date = date(milliseconds: ["timestamp", "date", "mills", "datetime"]
                    .lazy.map({ Self.integer(entry[$0]) }).first(where: { $0 > 0 }) ?? 0) else { return nil }
            // A calibrated value replaces the primary one, unless the answer also names the uncalibrated value:
            // the primary one is then the calibrated value already.
            let namesUncalibrated = positive(entry, ["auto_glucose_mgdl", "auto_mgdl", "autoMgdl", "uncalibrated_glucose_mgdl", "uncalibrated_mgdl",
                                                     "auto_glucose_mmol", "auto_mmol", "uncalibrated_glucose_mmol", "uncalibrated_mmol"]) != nil
            let calibrated = namesUncalibrated ? nil
                : positive(entry, ["calibrated_glucose_mgdl", "calibrated_mgdl", "calibratedMgdl"])
                    ?? positive(entry, ["calibrated_glucose_mmol", "calibrated_mmol"]).map({ $0 * Self.mgDlPerMmol })
            return JsonFollowerReading(date: date, mgdl: calibrated ?? primary)
        }

        // MARK: Insulin and carbs on board

        private func insulin(in root: Any) -> JsonFollowerIob? {
            if let array = root as? [Any] {
                return newest(in: array)
            }
            guard let object = root as? [String: Any] else { return nil }
            return ["readings", "entries"].reduce(insulin(object)) { found, key in
                Self.newer(found, newest(in: object[key] as? [Any] ?? []))
            }
        }

        private func newest(in array: [Any]) -> JsonFollowerIob? {
            array.reduce(nil) { found, element in Self.newer(found, (element as? [String: Any]).flatMap { insulin($0) }) }
        }

        /// The nested `journal` snapshot is preferred: only it carries eIOB and a time of its own.
        private func insulin(_ object: [String: Any]) -> JsonFollowerIob? {
            if let journal = object["journal"] as? [String: Any],
               let found = snapshot(journal, eiobKeys: ["journal_eiob", "eiob"]) {
                return found
            }
            return snapshot(object, eiobKeys: [])
        }

        private func snapshot(_ object: [String: Any], eiobKeys: [String]) -> JsonFollowerIob? {
            guard let date = date(milliseconds: Self.integer(object["timestamp"])) else { return nil }
            let iob = first(object, ["journal_iob", "iob"])
            let cob = first(object, ["journal_cob", "cob"])
            guard iob != nil || cob != nil else { return nil }
            return JsonFollowerIob(iob: iob, eiob: first(object, eiobKeys), cob: cob, date: date)
        }

        private mutating func note(_ candidate: JsonFollowerIob?) {
            newestIob = Self.newer(newestIob, candidate)
        }

        /// The first one found stays unless the other is later.
        private static func newer(_ current: JsonFollowerIob?, _ candidate: JsonFollowerIob?) -> JsonFollowerIob? {
            guard let candidate else { return current }
            guard let current else { return candidate }
            return candidate.date > current.date ? candidate : current
        }

        // MARK: GlucoWatch text

        mutating func glucoWatchText(_ text: String) -> [JsonFollowerReading] {
            var readings = [JsonFollowerReading]()
            for message in messages(in: text) {
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("{") || trimmed.hasPrefix("["), let found = try? outboundJson(trimmed), !found.isEmpty {
                    readings.append(contentsOf: found)
                } else if let found = textReading(trimmed) {
                    readings.append(found)
                }
            }
            return readings
        }

        /// The texts of an answer that may hold a value: the message, text and body fields of a JSON answer (a relay
        /// such as a bot's update list), else its lines.
        private func messages(in text: String) -> [String] {
            var found = [String]()
            if text.hasPrefix("{") || text.hasPrefix("["), let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                Self.collect(root, into: &found)
            } else {
                found = text.split(whereSeparator: \.isNewline).map(String.init)
            }
            return found.filter { candidate in
                let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.hasPrefix("{") || value.hasPrefix("[") || value.contains("GV:") || value.contains("MGDL:")
            }
        }

        private static func collect(_ node: Any, into texts: inout [String]) {
            if let object = node as? [String: Any] {
                for key in ["message", "text", "body"] {
                    if let value = object[key] as? String {
                        texts.append(value)
                    } else if let value = object[key], JSONSerialization.isValidJSONObject(value),
                              let data = try? JSONSerialization.data(withJSONObject: value) {
                        texts.append(String(decoding: data, as: UTF8.self))
                    }
                }
                // Sorted, so that the same answer always gives the same readings.
                for key in object.keys.sorted() {
                    object[key].map { collect($0, into: &texts) }
                }
            } else if let array = node as? [Any] {
                array.forEach { collect($0, into: &texts) }
            }
        }

        /// One `TS:...|GV:...` message.
        private mutating func textReading(_ message: String) -> JsonFollowerReading? {
            var fields = [String: String]()
            for part in message.split(separator: "|") {
                guard let colon = part.firstIndex(of: ":"), colon != part.startIndex else { continue }
                fields[part[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()] =
                    part[part.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let date = date(milliseconds: fields["TS"].flatMap({ Int64($0) })
                    ?? fields["TIMESTAMP"].flatMap({ Int64($0) }) ?? 0) else { return nil }
            func number(_ key: String) -> Double? { fields[key].flatMap { Double($0) } }
            guard let mgdl = number("MGDL") ?? number("GLUCOSE_MGDL")
                    ?? number("GV").map({ $0 * Self.mgDlPerMmol }) ?? number("MMOL").map({ $0 * Self.mgDlPerMmol }),
                  mgdl.isFinite, mgdl > 0 else { return nil }
            let iob = number("IOB").flatMap { $0.isFinite ? $0 : nil }
            let cob = number("COB").flatMap { $0.isFinite ? $0 : nil }
            if iob != nil || cob != nil {
                note(JsonFollowerIob(iob: iob, eiob: nil, cob: cob, date: date))
            }
            return JsonFollowerReading(date: date, mgdl: mgdl)
        }

        // MARK: Values

        /// The first of the keys that holds a number above zero.
        private func positive(_ entry: [String: Any], _ keys: [String]) -> Double? {
            keys.lazy.compactMap { Self.double(entry[$0]) }.first { $0 > 0 }
        }

        /// The first of the keys that holds a number.
        private func first(_ entry: [String: Any], _ keys: [String]) -> Double? {
            keys.lazy.compactMap { Self.double(entry[$0]) }.first
        }

        /// A finite JSON number or a string that reads as one. A JSON boolean is not a number.
        private static func double(_ value: Any?) -> Double? {
            let result: Double?
            if let number = value as? NSNumber {
                result = CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.doubleValue
            } else if let text = value as? String {
                result = Double(text.trimmingCharacters(in: .whitespaces))
            } else {
                result = nil
            }
            return result.flatMap { $0.isFinite ? $0 : nil }
        }

        /// The whole number of a time field, 0 when it holds none.
        private static func integer(_ value: Any?) -> Int64 {
            if let number = value as? NSNumber {
                guard CFGetTypeID(number) != CFBooleanGetTypeID(), abs(number.doubleValue) < 9.2e18 else { return 0 }
                return number.int64Value
            }
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces) else { return 0 }
            if let integer = Int64(text) { return integer }
            guard let number = Double(text), number.isFinite, abs(number) < 9.2e18 else { return 0 }
            return Int64(number)
        }

        /// The time of a value in milliseconds, whatever unit the sender counts in: seconds, milliseconds (also
        /// written with one extra zero), microseconds or nanoseconds. nil before 2000 and more than ten minutes ahead.
        private func date(milliseconds raw: Int64) -> Date? {
            let millis: Int64
            switch raw {
            case 1_000_000_000...9_999_999_999: millis = raw * 1000
            case 1_000_000_000_000...9_999_999_999_999: millis = raw
            case 10_000_000_000_000...99_999_999_999_999:
                guard raw % 10 == 0 else { return nil }
                millis = raw / 10
            case 1_000_000_000_000_000...9_999_999_999_999_999: millis = raw / 1000
            case 1_000_000_000_000_000_000...Int64.max: millis = raw / 1_000_000
            default: return nil
            }
            guard millis >= Self.earliestTimestamp, millis <= nowMillis + Self.futureTolerance else { return nil }
            return Date(timeIntervalSince1970: Double(millis) / 1000)
        }
    }
}

// MARK: - JSON address follower manager

/// The settings of the JSON address follower. The address and the headers may carry a token, so they are kept in
/// the Keychain; the format and the interval are ordinary settings.
enum JsonFollowerSettings {
    static let secretsID = "source"
    static let pollSecondsChoices = [30, 60, 120, 300]

    static func secretStore() -> OutboundApiSecretStoring {
        OutboundApiKeychainSecretStore(service: ConstantsHomeView.applicationName + ".jsonfollower")
    }

    /// Stores the address and headers and lets `JsonFollowManager` start again with them.
    @discardableResult
    static func save(url: String, headers: String, store: OutboundApiSecretStoring = secretStore(), defaults: UserDefaults = .standard) -> Bool {
        let stored = store.save(OutboundApiSecrets(url: url, headers: headers), id: secretsID)
        remember(url, defaults: defaults)
        changed(defaults: defaults)
        return stored
    }

    /// The host shown on Home and in Settings, and a fingerprint that tells one address from another, so that
    /// neither screen reads the Keychain. Also called when the follower starts: the Keychain outlives a
    /// reinstall of the app, these values do not.
    static func remember(_ url: String, defaults: UserDefaults = .standard) {
        let normalized = JsonFollowerParser.normalizedURL(url)
        let host = normalized?.host
        let fingerprint = normalized.map { address in
            SHA256.hash(data: Data(address.absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        if defaults.jsonFollowerHost != host { defaults.jsonFollowerHost = host }
        if defaults.jsonFollowerFingerprint != fingerprint { defaults.jsonFollowerFingerprint = fingerprint }
    }

    /// Call after the format or the interval changed.
    static func changed(defaults: UserDefaults = .standard) {
        defaults.jsonFollowerLastError = nil
        defaults.jsonFollowerRevision += 1
    }
}

enum JsonFollowerError: Error, Equatable {
    case http(status: Int, body: String)
    case unreadable
}

/// The request a JSON address gets, and what of its readings is passed on.
enum JsonFollowerRequest {
    static func make(url: URL, headers: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json, text/plain", forHTTPHeaderField: "Accept")
        for header in OutboundApiRequestBuilder.parseHeaders(headers) {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        return request
    }

    /// The last day of readings, newest first, which is the order the follower delegate takes them in.
    static func followerReadings(_ readings: [JsonFollowerReading], now: Date) -> [FollowerBgReading] {
        let oldest = now.addingTimeInterval(-TimeInterval(ConstantsFollower.maxiumDaysOfReadingsToDownload) * 24 * 3600)
        return readings.filter { $0.date >= oldest }.sorted { $0.date > $1.date }
            .map { FollowerBgReading(timeStamp: $0.date, sgv: $0.mgdl) }
    }
}

/// Reads glucose from the address the person typed (Glucy's "API source"): a GET with their headers, answered with
/// JSON or GlucoWatch text (`JsonFollowerParser`). The keep-alive and timer structure is the calendar follower's.
class JsonFollowManager: NSObject {
    typealias Fetch = (URLRequest) async throws -> (Data, URLResponse)

    private let keyValueObserverTimeKeeper = KeyValueObserverTimeKeeper()
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryJsonFollowManager)
    private let coreDataManager: CoreDataManager
    private let bgReadingsAccessor: BgReadingsAccessor
    private weak var followerDelegate: FollowerDelegate?
    private let backgroundKeepAliveManager: FollowerBackgroundKeepAliveManaging
    private let secretStore: OutboundApiSecretStoring
    private let fetch: Fetch
    private let startsInitialDownload: Bool

    private let applicationManagerKeyDownloadWhenAppWillEnterForeground = "JsonFollowManager-DownloadWhenAppWillEnterForeground"
    private var invalidateDownLoadTimerClosure: (() -> Void)?
    private var isDownloading = false
    private var lastDownloadStartedAt: Date?

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    init(
        coreDataManager: CoreDataManager,
        followerDelegate: FollowerDelegate,
        backgroundKeepAliveManager: FollowerBackgroundKeepAliveManaging,
        secretStore: OutboundApiSecretStoring = JsonFollowerSettings.secretStore(),
        fetch: @escaping Fetch = { try await JsonFollowManager.session.data(for: $0) },
        startsInitialDownload: Bool = true
    ) {
        self.coreDataManager = coreDataManager
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        self.followerDelegate = followerDelegate
        self.backgroundKeepAliveManager = backgroundKeepAliveManager
        self.secretStore = secretStore
        self.fetch = fetch
        self.startsInitialDownload = startsInitialDownload

        super.init()

        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.isMaster.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.followerDataSourceType.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.jsonFollowerRevision.rawValue, options: .new, context: nil)

        verifyUserDefaultsAndStartOrStopFollowMode()
    }

    /// creates a bgReading for a reading from the address, not saved in Core Data
    func createBgReading(followGlucoseData: FollowerBgReading) -> BgReading {
        let bgReading = BgReading(timeStamp: followGlucoseData.timeStamp, sensor: nil, calibration: nil, rawData: followGlucoseData.sgv, deviceName: nil, nsManagedObjectContext: coreDataManager.mainManagedObjectContext)

        bgReading.calculatedValue = followGlucoseData.sgv

        let (calculatedValueSlope, hideSlope) = findSlope()
        bgReading.calculatedValueSlope = calculatedValueSlope
        bgReading.hideSlope = hideSlope

        return bgReading
    }

    /// Asks the address, unless it was asked less than one interval ago and `force` is false (the keep-alive and
    /// heartbeat ticks come more often than the interval).
    func download(force: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.download(force: force) }
            return
        }

        guard !UserDefaults.standard.isMaster, UserDefaults.standard.followerDataSourceType == .jsonURL, !isDownloading else { return }

        let interval = TimeInterval(UserDefaults.standard.jsonFollowerPollSeconds)
        if !force, let lastDownloadStartedAt, abs(Date().timeIntervalSince(lastDownloadStartedAt)) < interval - 2 { return }

        let secrets = secretStore.load(id: JsonFollowerSettings.secretsID)
        guard let url = JsonFollowerParser.normalizedURL(secrets.url) else {
            trace("    no address for the JSON follower", log: log, category: ConstantsLog.categoryJsonFollowManager, type: .info)
            return
        }

        trace("in download", log: log, category: ConstantsLog.categoryJsonFollowManager, type: .info, troubleshooting: .detailed(.follower(source: .jsonAddress, activity: .downloadStarted)))

        isDownloading = true
        lastDownloadStartedAt = Date()
        invalidateDownLoadTimerClosure?()

        let request = JsonFollowerRequest.make(url: url, headers: secrets.headers)
        let format = JsonFollowerFormat(rawValue: UserDefaults.standard.jsonFollowerFormat) ?? .outboundJson
        let revision = UserDefaults.standard.jsonFollowerRevision
        let fetch = self.fetch

        Task { @MainActor [weak self] in
            let result: Result<JsonFollowerPayload, Error>
            do {
                let (data, response) = try await fetch(request)
                result = Result { try JsonFollowManager.payload(data: data, response: response, format: format) }
            } catch {
                result = .failure(error)
            }
            self?.finished(result, revision: revision)
        }
    }

    static func payload(data: Data, response: URLResponse, format: JsonFollowerFormat) throws -> JsonFollowerPayload {
        let body = String(decoding: data, as: UTF8.self)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200 ..< 300).contains(status) {
            throw JsonFollowerError.http(status: status, body: String(body.prefix(160)))
        }
        do {
            return try JsonFollowerParser.parse(body, format: format, now: Date())
        } catch {
            throw JsonFollowerError.unreadable
        }
    }

    private func finished(_ result: Result<JsonFollowerPayload, Error>, revision: Int) {
        isDownloading = false

        // an answer to a request made before the settings or the source changed is of no use any more
        guard !UserDefaults.standard.isMaster, UserDefaults.standard.followerDataSourceType == .jsonURL else { return }
        guard revision == UserDefaults.standard.jsonFollowerRevision else {
            download(force: true)
            return
        }

        switch result {
        case let .success(payload):
            received(payload)
        case let .failure(error):
            failed(error)
        }

        scheduleNewDownload()
    }

    private func received(_ payload: JsonFollowerPayload) {
        ExperimentalRemoteIobStore.jsonFollower.update(payload.iob.flatMap(ExperimentalRemoteIob.init(jsonFollower:)))

        guard !payload.readings.isEmpty else {
            UserDefaults.standard.jsonFollowerLastError = Texts_SettingsView.jsonFollowerNoReadings
            trace("    no readings in the answer", log: log, category: ConstantsLog.categoryJsonFollowManager, type: .info, troubleshooting: .standard(.follower(source: .jsonAddress, activity: .noReadings)))
            return
        }

        UserDefaults.standard.jsonFollowerLastError = nil
        UserDefaults.standard.timeStampOfLastFollowerConnection = Date()

        var followGlucoseDataArray = JsonFollowerRequest.followerReadings(payload.readings, now: Date())
        trace("    received %{public}@ reading(s)", log: log, category: ConstantsLog.categoryJsonFollowManager, type: .info, troubleshooting: .standard(.follower(source: .jsonAddress, activity: .downloadSucceeded(readingCount: followGlucoseDataArray.count))), followGlucoseDataArray.count.description)
        followerDelegate?.followerInfoReceived(followGlucoseDataArray: &followGlucoseDataArray)
    }

    /// What the screen says about a failed request. It may quote the server.
    static func message(for error: Error) -> String {
        switch error {
        case let JsonFollowerError.http(status, body):
            return String(format: Texts_SettingsView.jsonFollowerHttpError, status, body)
        case JsonFollowerError.unreadable:
            return Texts_SettingsView.jsonFollowerUnreadable
        default:
            return error.localizedDescription
        }
    }

    private func failed(_ error: Error) {
        // The trace must not quote the server or the address, it can end up in a report.
        let traceDetail: String
        switch error {
        case let JsonFollowerError.http(status, _):
            traceDetail = "HTTP \(status)"
        case JsonFollowerError.unreadable:
            traceDetail = "unreadable answer"
        default:
            traceDetail = "\((error as NSError).domain) \((error as NSError).code)"
        }
        UserDefaults.standard.jsonFollowerLastError = Self.message(for: error)
        trace("    download failed: %{public}@", log: log, category: ConstantsLog.categoryJsonFollowManager, type: .error, troubleshooting: .standard(.follower(source: .jsonAddress, activity: .downloadFailed)), traceDetail)
    }

    /// taken from xdripplus
    private func findSlope() -> (calculatedValueSlope: Double, hideSlope: Bool) {
        let last2Readings = bgReadingsAccessor.getLatestBgReadings(limit: 3, howOld: 1, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false, includingSuppressed: true)
        guard last2Readings.count >= 2 else { return (0, true) }
        let (slope, hide) = last2Readings[0].calculateSlope(lastBgReading: last2Readings[1])
        return (slope, hide)
    }

    private func scheduleNewDownload() {
        invalidateDownLoadTimerClosure?()
        // in heartbeat mode the heartbeat decides when to ask again
        guard UserDefaults.standard.followerBackgroundKeepAliveType != .heartbeat else { return }

        let downloadTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(UserDefaults.standard.jsonFollowerPollSeconds), repeats: false) { [weak self] _ in
            self?.download()
        }
        invalidateDownLoadTimerClosure = {
            downloadTimer.invalidate()
        }
    }

    private func verifyUserDefaultsAndStartOrStopFollowMode() {
        if !UserDefaults.standard.isMaster && UserDefaults.standard.followerDataSourceType == .jsonURL {
            ApplicationManager.shared.addClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyDownloadWhenAppWillEnterForeground, closure: { [weak self] in
                self?.download(force: true)
            })

            backgroundKeepAliveManager.start(for: .jsonAddress)

            JsonFollowerSettings.remember(secretStore.load(id: JsonFollowerSettings.secretsID).url)

            if startsInitialDownload {
                download(force: true)
            }
        } else {
            backgroundKeepAliveManager.stop(for: .jsonAddress)
            ApplicationManager.shared.removeClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyDownloadWhenAppWillEnterForeground)
            invalidateDownLoadTimerClosure?()
            ExperimentalRemoteIobStore.jsonFollower.clear()
        }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard let keyPath = keyPath,
              let keyPathEnum = UserDefaults.Key(rawValue: keyPath),
              keyValueObserverTimeKeeper.verifyKey(forKey: keyPathEnum.rawValue, withMinimumDelayMilliSeconds: 200) else {
            return
        }

        switch keyPathEnum {
        case .isMaster, .followerDataSourceType, .jsonFollowerRevision:
            // the answer of another address must not stay on screen
            ExperimentalRemoteIobStore.jsonFollower.clear()
            verifyUserDefaultsAndStartOrStopFollowMode()

        default:
            break
        }
    }

    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.isMaster.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.followerDataSourceType.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.jsonFollowerRevision.rawValue)
        ApplicationManager.shared.removeClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyDownloadWhenAppWillEnterForeground)
        invalidateDownLoadTimerClosure?()
        backgroundKeepAliveManager.stop(for: .jsonAddress)
    }
}
